package org.openmobifitness.core

/** One decoder per physical connection. No control point is acquired by decoding. */
class AppleDecoder(private val name: String, discovered: String) {
    private val protocol = MobiProfiles.select(name, discovered.split(',').toSet())
    // Map Core Bluetooth properties explicitly. Never acquire an FTMS control point on discovery.
    fun setup(service: String, key: String, readable: Boolean, subscribable: Boolean): Int {
        if (protocol == Protocol.UNKNOWN || !readable && !subscribable) return 0
        val endpoint = GattEndpoint(service,key,(if (readable) 2 else 0) or (if (subscribable) 16 else 0))
        val steps = GattPlan.initialization(protocol,name,listOf(endpoint))
        val read = steps.any { it.action == GattAction.READ }
        val subscribe = subscribable && steps.any { it.action == GattAction.NOTIFY }
        val motion = subscribe && GattPlan.isMeasurement(protocol,endpoint)
        return (if (read) 1 else 0) or (if (subscribe) 2 else 0) or (if (motion) 4 else 0)
    }

    private val vendor = MobiProfiles.officialFtms(name)
    private val mobi = MobiSession(protocol, name)
    private val ftms = MobiFtmsSession(name)
    private var values = Metrics()
    private var times = MetricTimes()
    val family get() = protocol.name
    val energyPower get() = if (protocol == Protocol.FTMS) ftms.energyPower else mobi.energyPower
    val energyRate get() = if (protocol == Protocol.FTMS) ftms.energyRate else mobi.energyRate
    private var ftmsMachine = Machine.UNKNOWN
    val equipment get() = (if (protocol == Protocol.FTMS) ftmsMachine else mobi.machine).name
    var freshLevel: Double? = null
        private set

    // A decoder never owns the radio. This compatibility probe describes the
    // MB-EP capture. Live transport additionally validates the discovered GATT
    // endpoints and calls target() only for the current physical link.
    val supportsLevel get() = protocol == Protocol.V1 && name.startsWith("MB-EP", true) &&
        mobi.profile.kind == 11 && mobi.profile.subtype == 17 && mobi.canWriteResistance &&
        mobi.template?.let(Protocols::isV1State) == true
    fun levelCommand(level: Int): ByteArray? =
        if (supportsLevel && level in 1..24) mobi.resistanceCommand(level) else null

    private var feature = false
    private var identified = false
    private var rangeValid = true
    private var motionSeen = false
    private var machineConflict = false
    private var lastType: Machine? = null
    private var sawTreadmill = false
    var revoked = false
        private set

    val details get() = if (protocol == Protocol.FTMS) ftms.details else mobi.details
    val levels get() = if (protocol == Protocol.FTMS) ftms.range else mobi.range
    val feedbackExpected get() = protocol == Protocol.FTMS || mobi.canReadResistance
    val vendorControl get() = protocol == Protocol.FTMS && vendor
    val requiresResponse get() = protocol == Protocol.FTMS && !vendor
    val delayedSubscription get() = protocol == Protocol.V1 && name.startsWith("MB-HW")
    val foldReported get() = details.supportFold
    val foldPosition get() = details.foldedState?.takeIf { foldReported && it in 0..1 }
    // Fold pose labels and mechanical actuation have no iOS hardware evidence.
    val mechanicalWriteAllowed get() = false
    val healthy get() = !revoked && !details.emergencyStop && (details.errorCode ?: 0) == 0 &&
        !machineConflict && !sawTreadmill && equipment != "TREADMILL"
    val allowsLevel: Boolean
        get() {
            val limits = levels ?: return false
            if (!healthy || !rangeValid || limits.max <= limits.min ||
                equipment !in setOf("BIKE","ELLIPTICAL","ROWER")) return false
            return when (protocol) {
                Protocol.V1 -> motionSeen && mobi.canWriteResistance && mobi.template?.let(Protocols::isV1State) == true &&
                    (mobi.profile.kind != 11 || mobi.profile.subtype != 17 || name.startsWith("MB-EP",true))
                Protocol.V2 -> identified && mobi.canWriteResistance
                Protocol.FTMS -> feature && motionSeen && (!vendor || limits.max <= 25.5)
                Protocol.HUANTONG -> motionSeen && mobi.canWriteResistance
                else -> false
            }
        }
    // Packets alone are not authorization. In particular a name-only advertisement,
    // heart-rate endpoint, unrelated frame or missing FTMS feature cannot grant it.
    fun target(level: Double): ByteArray? {
        if (!allowsLevel || levels?.contains(level) != true) return null
        if (protocol == Protocol.FTMS) return if (vendor) MobiCommands.ftmsResistance(level) else Protocols.ftmsResistance(level)
        if (level % 1.0 != 0.0) return null
        return mobi.resistanceCommand(level.toInt())
    }
    fun confirmSetpoint(level: Double) {
        if (allowsLevel && !feedbackExpected && levels?.contains(level) == true) mobi.commandedResistance(level.toInt())
    }
    fun initializeWeight(kg: Int): ByteArray? =
        if (protocol == Protocol.HUANTONG && healthy && kg in 20..300) MobiCommands.huantongWeight(kg) else null
    fun prerequisite(): ByteArray? = if (!healthy) null else when (protocol) {
        Protocol.V2 -> if (identified) MobiCommands.unlock else null
        Protocol.FTMS -> if (ftmsMachine != Machine.UNKNOWN) byteArrayOf(0) else null
        else -> null
    }
    fun statusCommand(status: Int): ByteArray? {
        if (!healthy || status !in 0..2) return null
        return when (protocol) {
            Protocol.V2 -> if (identified && mobi.uploadMode in 2..3 &&
                mobi.machine in setOf(Machine.BIKE,Machine.ELLIPTICAL,Machine.ROWER)) MobiCommands.v2Status(status) else null
            Protocol.FTMS -> if (allowsLevel) MobiCommands.ftmsStatus(status) else null
            else -> null
        }
    }
    private fun track(type: Machine) {
        if (type == Machine.UNKNOWN) return
        if (lastType != null && lastType != type) machineConflict = true
        lastType = type
        if (type == Machine.TREADMILL) sawTreadmill = true
    }

    fun activeSecond() {
        if (protocol == Protocol.FTMS) ftms.activeSecond() else mobi.activeSecond()
    }
    fun reset() {
        mobi.resetTrainingCalculations()
        ftms.resetTrainingCalculations()
    }
    // Preserve the negotiated profile and GATT layout. Measurements and
    // pending intent belong to the previous person, even on the same link.
    fun clearUser() {
        values = Metrics()
        times = MetricTimes()
        freshLevel = null
        motionSeen = false
        reset()
    }

    fun pulse(now: Long): Int? = times.fresh(values,now).heartBpm

    fun input(key: String, bytes: ByteArray, now: Long): Boolean {
        freshLevel = null
        val packet = when {
            key == "2a37" -> Protocols.heart(bytes)?.let { Metrics(heartBpm = it) }
            protocol != Protocol.FTMS -> {
                if (key == "2a19") mobi.battery(bytes)
                if (protocol == Protocol.V2) {
                    if (key == "8802") identified = bytes.size >= 2
                    if (key == "8806") rangeValid = Protocols.v2Range(bytes) != null
                }
                val decoded = mobi.receive(key, bytes)
                if (key == "8802" && identified || mobi.lastMotion) track(mobi.machine)
                if (mobi.lastMotion && decoded != null) motionSeen = true
                decoded
            }
            key == "2ad6" -> {
                ftms.range = if (vendor) Protocols.mobiFtmsRange(bytes) else Protocols.ftmsRange(bytes)
                null
            }
            key in setOf("2acd","2ace","2ad1","2ad2") -> {
                val parsed = if (vendor) ftms.receive(key, bytes) else Protocols.ftmsData(key, bytes)
                if (parsed != null) ftmsMachine = when (key) {
                    "2ace" -> Machine.ELLIPTICAL
                    "2ad1" -> Machine.ROWER
                    "2ad2" -> Machine.BIKE
                    else -> Machine.TREADMILL
                }
                if (parsed != null) { motionSeen = true; track(ftmsMachine) }
                parsed?.copy(resistance = parsed.resistance?.takeIf { it >= 0 && ftms.range?.contains(it) != false })
            }
            else -> {
                if (key == "2acc") feature = bytes.size >= 8 && (bytes[4].toInt() and 4) != 0
                if (key == "2ada" && bytes.firstOrNull()?.toInt() == -1) revoked = true
                ftms.metadata(key, bytes)
                null
            }
        }?.validated() ?: return false
        freshLevel = packet.resistance
        times = times.update(packet, now)
        values = values.merge(packet)
        return true
    }
    fun reading(now: Long): Metrics {
        val m = times.fresh(values, now)
        fun recent(id: MetricId) = times.received[id]?.let { now - it in 0L until 5000L } == true
        return m.copy(resistance = m.resistance.takeIf { recent(MetricId.RESISTANCE) },
            distanceM = m.distanceM.takeIf { recent(MetricId.DISTANCE) },
            caloriesKcal = m.caloriesKcal.takeIf { recent(MetricId.CALORIES) },
            strokes = m.strokes.takeIf { recent(MetricId.STROKES) },
            inclinePercent = m.inclinePercent.takeIf { recent(MetricId.INCLINE) })
    }
}
