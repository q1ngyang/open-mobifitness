package org.openmobifitness.core

// The Android Session includes JVM-only persistence types. Only these fields
// participate in the shared calculator's restore operation.
class Session(val distanceM: Double?, val caloriesKcal: Double?, val distanceEstimated: Boolean,
              val caloriesEstimated: Boolean, val energyModel: String)

class AppleTelemetry(equipment: String, family: String, private val kg: Double, private val met: Double) {
    private val machine = Machine.entries.find { it.name == equipment } ?: Machine.UNKNOWN
    private val protocol = Protocol.entries.find { it.name == family } ?: Protocol.UNKNOWN
    private val totals = TelemetryTotals()
    val distanceEstimated get() = totals.distanceEstimated
    val caloriesEstimated get() = totals.caloriesEstimated
    val energyModel get() = totals.energyModel

    fun restore(last: Metrics, distanceEstimated: Boolean, caloriesEstimated: Boolean, model: String) {
        totals.restore(Session(last.distanceM,last.caloriesKcal,distanceEstimated,caloriesEstimated,model),last)
    }

    fun rebase() = totals.rebase()
    fun observe(raw: Metrics, ms: Long, active: Boolean, source: AppleDecoder?): Metrics {
        totals.update(raw,ms,active,machine,protocol,kg,met,
            if (raw.cadence != null) source?.energyPower else null,
            if (raw.cadence != null) source?.energyRate else null)
        return raw.copy(distanceM=totals.distanceM,caloriesKcal=totals.caloriesKcal,strokes=totals.strokes,
            stepCount=totals.steps,jumpCount=totals.jumps,repetitions=totals.repetitions,
            jumpInterruptions=totals.jumpInterruptions,distanceEstimated=distanceEstimated)
    }

    // Simulation and recovery have no device clock, counter moduli or protocol
    // metadata. On a live link observe() takes the original decoder packet.
    fun counters(cadence: Double?, speed: Double?, power: Double?, estimated: Boolean, rate: Double?,
                 distance: Double?, virtual: Boolean, calories: Double?, strokes: Int?, steps: Int?,
                 jumps: Int?, reps: Int?, breaks: Int?) =
        Metrics(cadence=cadence,speedMps=speed,powerW=power,powerEstimated=estimated,stepRate=rate,
            distanceM=distance,distanceEstimated=virtual,caloriesKcal=calories,strokes=strokes,
            stepCount=steps,jumpCount=jumps,repetitions=reps,jumpInterruptions=breaks)
}
