import CoreBluetooth
import OpenProtocol

// Each connection owns a read-only query. A late reading may update the
// reported state, but cannot authorize an operation or imply a direction.
enum FoldReadback:Equatable {
    case idle, reading(UUID), timedOut, failed
    var pending:Bool { if case .reading = self { return true }; return false }

    mutating func start(available:Bool) -> UUID? {
        guard available,!pending else { return nil }
        let token = UUID()
        self = .reading(token)
        return token
    }
    mutating func expire(_ token:UUID) {
        if self == .reading(token) { self = .timedOut }
    }
    mutating func receive(_ bytes:Data?) {
        guard let bytes else { if pending { self = .failed }; return }
        guard bytes.count >= 3,bytes.starts(with:[3,1]) else { return }
        self = .idle
    }
    func message(known:Bool) -> String {
        switch self {
        case .timedOut: return "fold_timeout"
        case .failed: return "fold_failed"
        case .reading: return "fold_unknown"
        case .idle: return known ? "fold_ready" : "fold_unknown"
        }
    }
}

// Per-scan evidence, never used to grant a write capability.
struct DiscoveryHints {
    private static let recognized: Set<String> = ["8800","ffe0","fff0","ffc0","2902","1826","180d"]
    private(set) var advertised: String?
    private(set) var services = Set<String>()
    mutating func merge(name:String?, services:[String]) {
        if let name, !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            advertised = String(name.prefix(120))
        }
        self.services.formUnion(services.map { $0.lowercased() }.filter(Self.recognized.contains))
    }
    func isHeart(name:String) -> Bool {
        let upper = name.uppercased()
        return services.contains("180d") && services.isDisjoint(with:["8800","ffe0","1826"]) &&
            !upper.hasPrefix("MB-") && !upper.hasPrefix("MOBI")
    }
    func accepts(name:String) -> Bool {
        !services.isEmpty || ["MB-","MOBI","AT-R","FIBONACCI","MRH-","MBH-","MEH-","MTH-"].contains {
            name.uppercased().hasPrefix($0)
        }
    }
}

struct Discovery<Device>:Identifiable {
    let id:UUID
    let peripheral:Device
    let hints:DiscoveryHints
    let rssi:Int
    let name:String
    let heart:Bool
}
typealias Nearby = Discovery<CBPeripheral>

struct ScanRound<Device> {
    struct Request {
        let id:UUID
        let name:String
        let heart:Bool
    }
    private var starts = [Int64]()
    private(set) var token:UUID?
    private(set) var target:Request?
    private(set) var items = [Discovery<Device>]()
    private(set) var reports = 0, accepted = 0

    mutating func begin(now:Int64,target:Request? = nil) -> UUID? {
        guard token == nil else { return nil }
        starts.removeAll { now-$0 >= 30_000 }
        items.removeAll()
        reports = 0; accepted = 0
        guard starts.count < 4 else { return nil }
        starts.append(now)
        self.target = target
        token = UUID()
        return token
    }
    mutating func end(clear:Bool = false) {
        token = nil
        target = nil
        if clear { items.removeAll() }
    }
    @discardableResult
    mutating func see(_ id:UUID,device:Device,name:String?,cached:String?,services:[String],
                      rssi:Int,round:UUID,known:Bool = false) -> Discovery<Device>? {
        guard token == round else { return nil }
        reports += 1
        let previous = items.firstIndex { $0.id == id }
        var hints = previous.map { items[$0].hints } ?? DiscoveryHints()
        hints.merge(name:name,services:services)
        let request = target.flatMap { $0.id == id ? $0 : nil }
        let fallback = (cached ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let display = hints.advertised ?? String((fallback.isEmpty ? request?.name ?? "" : fallback).prefix(120))
        guard request != nil || known || hints.accepts(name:display) else { return nil }
        accepted += 1
        let item = Discovery(id:id,peripheral:device,hints:hints,rssi:rssi == 127 ? -127 : rssi,
                             name:display,heart:request?.heart ?? hints.isHeart(name:display))
        if let previous { items.remove(at:previous) }
        // Match Android's strongest 80. Eviction also forgets the name and services.
        let index = items.firstIndex { $0.rssi < item.rssi } ?? items.endIndex
        items.insert(item,at:index)
        if items.count > 80 { items.removeLast() }
        return item
    }
}

func bytes(_ data: Data) -> KotlinByteArray {
    let buffer = KotlinByteArray(size: Int32(data.count))
    for (i, byte) in data.enumerated() { buffer.set(index: Int32(i), value: Int8(bitPattern: byte)) }
    return buffer
}

private func millis() -> Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1000) }

// Each Link owns its own gate. A battery notification or an embedded pulse
// can arrive before the first measurement subscription finishes.
struct MeasurementSubscriptions<Key:Hashable> {
    private(set) var required = Set<Key>()
    private var subscribed = Set<Key>()
    private(set) var ready = false
    private(set) var failed = false

    mutating func register(_ key:Key,actions:Int32) {
        if actions & 6 == 6 { required.insert(key) }
    }
    mutating func update(_ key:Key,success:Bool,expected:Bool) {
        guard !failed,required.contains(key) else { return }
        if !success && (expected || subscribed.contains(key)) {
            failed = true
            ready = false
        } else if success && expected {
            subscribed.insert(key)
        }
    }
    mutating func finish() -> Bool {
        ready = !failed && !required.isEmpty && subscribed == required
        return ready
    }
    // A peripheral can be subscribed and still have no recent movement.
    // Heart rate has its own expiry and must never refresh this indication.
    func receivingMotion(heart:Bool,last:Int64?,now:Int64) -> Bool {
        guard ready,!heart,let last,last >= 0,now >= last else { return false }
        return now-last < 5000
    }
    mutating func expire() -> Bool {
        guard !ready,!failed else { return false }
        failed = true
        return true
    }
}

// Use the same sensor endpoints as BleClient.receive. Control receipts
// and capability reads are useful log events, but aren't sensor samples.
struct SensorPackets {
    private static let endpoints:Set<String> = [
        "ffe1","ffe4","ffea","ffeb","fff4","8811","8812","8813","8814",
        "2ad1","2ad2","2ace","2acd","2a37","fff1"
    ]
    private(set) var received = 0
    private(set) var parsed = 0
    private(set) var last: Int64?

    mutating func receive(_ endpoint:String,valid:Bool,at now:Int64) {
        guard Self.endpoints.contains(endpoint) else { return }
        received += 1
        if valid { parsed += 1 }
        last = now
    }
}

// Core Bluetooth callbacks and all app actions are confined to the main queue.
final class Radio: NSObject, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    private var scanRound = ScanRound<CBPeripheral>()
    var nearby:[Nearby] { scanRound.items.filter { row in !links.values.contains { $0.item.id == row.id } } }
    var seeking:UUID? { scanRound.target?.id }
    var scanCount:Int { scanRound.reports }
    private(set) var links = [Bool: Link]()
    // Session-scoped display hint only. It cannot reconnect, authorize a
    // control, or turn an imported or heart-rate accessory into equipment.
    private(set) var lastEquipmentRequest:UUID?
    private var closing = Set<UUID>()
    #if DEBUG && targetEnvironment(simulator)
    let emptyFixture = ProcessInfo.processInfo.arguments.contains("-emptyScanFixture") &&
        UUID(uuidString:ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"] ?? "") != nil
    #endif
    var available: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if emptyFixture { return true }
        #endif
        return manager?.state == .poweredOn
    }
    var scanning: Bool { scanRound.token != nil }
    private(set) var status = "idle"
    private var issues = [Bool:ConnectionAttempt.Issue]()
    func issue(_ heart:Bool) -> ConnectionAttempt.Issue? { issues[heart] }
    func channelStatus(heart:Bool) -> String {
        if let request = attempts[heart] { return request.phase.labelKey }
        if links[heart]?.ready == true { return "connected" }
        if let issue = issues[heart] { return issue.rawValue }
        if status != "idle" { return status }
        return "disconnected"
    }
    private var channels = [Bool:SensorPackets]()
    func packets(heart:Bool) -> SensorPackets { channels[heart] ?? SensorPackets() }
    private(set) var events = [String]()
    var log:DiagnosticLog?
    var tracing = true
    private var sequence = 0
    func event(_ kind:String,endpoint:String = "") {
        let detail = "\(millis()) \(kind) \(endpoint)"
        events.append(detail)
        if events.count > 32 { events.removeFirst(events.count-32) }
        log?.append(.events,detail)
    }
    func packet(_ data:Data,parsed good:Bool,heart:Bool,endpoint:String,tx:Bool = false,redact:Bool = false) {
        let now = millis()
        if !tx { channels[heart,default:SensorPackets()].receive(endpoint,valid:good,at:now) }
        guard tracing else { return }
        sequence += 1
        let kind = tx ? "tx" : good ? "rx" : "rx-other"
        let details = "seq=\(sequence) monoMs=\(now) \(heart ? "HR" : "EQ") \(kind):\(endpoint) len=\(data.count)"
        log?.append(.packets,details+" "+DiagnosticLog.bytes(data,endpoint:endpoint,redact:redact))
    }
    func report(demo:Bool,model:String = "iOS",feedback:Feedback? = nil,request:Int? = nil,revision:Int = 0) throws -> String {
        guard let log else { throw CocoaError(.fileReadNoSuchFile) }
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        let build = bundle.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""
        var lines = ["OpenMOBI diagnostics 5", "\(version) (\(build)) \(bundle.bundleIdentifier ?? "")",
            "iOS \(ProcessInfo.processInfo.operatingSystemVersionString) model=\(model) at \(ISO8601DateFormatter().string(from:Date()))",
            "monoMs=\(millis()) powerSave=\(ProcessInfo.processInfo.isLowPowerModeEnabled) simulated=\(demo) trace=\(tracing)",
            "state=\(status) scan=\(scanning) reports=\(scanCount) accepted=\(scanRound.accepted) unique=\(scanRound.items.count) seq=\(sequence)"]
        for key in [false,true] {
            let counts = packets(heart:key)
            let age = counts.last.map { String(millis()-$0) } ?? "-"
            let state = channelStatus(heart:key)
            let link = links[key]?.diagnosis ?? ""
            lines.append((key ? "heart " : "equipment ")+state+" "+link +
                " received=\(counts.received) parsed=\(counts.parsed) lastPacketAgeMs=\(age)")
        }
        if let feedback {
            lines.append(feedback.diagnostic(request:request,revision:revision,at:ProcessInfo.processInfo.systemUptime))
        }
        return try String(lines.joined(separator:"\n").prefix(4096))+"\n"+log.snapshot()
    }
    func clearEvents() throws {
        guard let log else { throw CocoaError(.fileNoSuchFile) }
        try log.clear()
        events.removeAll()
        changed()
    }
    var changed: () -> Void = {}
    var measurement: () -> Void = {}
    var remember:(Nearby,Bool,String)->Void = { _,_,_ in }
    var weight:()->Int = { 70 }
    var feedback: (Double) -> Void = { _ in }
    var sent: (Bool) -> Void = { _ in }

    func enable() {
        guard manager == nil else { return }
        #if DEBUG && targetEnvironment(simulator)
        if emptyFixture { return }
        if ProcessInfo.processInfo.arguments.contains("-deniedFixture") {
            status = "denied"
            changed()
            return
        }
        #endif
        manager = CBCentralManager(delegate: self, queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "OpenMOBI.radio"])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: status = "idle"
        case .unauthorized: status = "denied"
        case .poweredOff: status = "ble_unavailable"
        default: status = "off"
        }
        if central.state != .poweredOn {
            scanRound.end(clear:true)
            attempts.removeAll()
            links.removeAll()
            issues.removeAll()
            closing.removeAll()
        }
        changed()
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        // A killed process cannot recover a pending control or an in-flight write.
        central.stopScan()
        for p in dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] {
            central.cancelPeripheralConnection(p)
        }
        status = "idle"
        changed()
    }

    private var attempts = [Bool:ConnectionAttempt]()
    func pending(_ heart:Bool) -> Bool { attempts[heart] != nil }

    func stop() {
        if let target = scanRound.target {
            disconnect(target.heart,issue:.cancelled)
            return
        }
        endScan()
        changed()
    }

    private func endScan() {
        guard scanning else { return }
        event("scan-end",endpoint:"reports=\(scanCount) accepted=\(scanRound.accepted) unique=\(scanRound.items.count)")
        scanRound.end()
        manager?.stopScan()
    }

    func scan() {
        guard available,!scanning,!pending(false) else { return }
        startScan(target:nil)
    }

    private func startScan(target:ScanRound<CBPeripheral>.Request?) {
        if scanning {
            // Do not steal a different role's recovery scan.
            if scanRound.target != nil {
                if let target { useCached(target) }
                return
            }
            endScan()
        }
        let now = millis()
        guard let id = scanRound.begin(now:now,target:target) else {
            event("scan-rate-limit")
            status = "ble_scan_rate_limit"
            if let target { useCached(target) }
            changed()
            return
        }
        status = "idle"
        let delay = target.flatMap { attempts[$0.heart]?.enter(.searching,at:now) } ?? 12_000
        event(target == nil ? "scan-start" : "scan-reconnect")
        manager?.scanForPeripherals(withServices:nil,options:[CBCentralManagerScanOptionAllowDuplicatesKey:true])
        changed()
        DispatchQueue.main.asyncAfter(deadline:.now()+Double(delay)/1000) { [weak self] in
            guard let self,self.scanRound.token == id else { return }
            self.endScan()
            if let target { self.useCached(target) }
            self.changed()
        }
    }

    func centralManager(_ central:CBCentralManager,didDiscover peripheral:CBPeripheral,
                        advertisementData info:[String:Any],rssi RSSI:NSNumber) {
        guard central === manager,let round = scanRound.token else { return }
        let services = [CBAdvertisementDataServiceUUIDsKey,CBAdvertisementDataOverflowServiceUUIDsKey].flatMap {
            info[$0] as? [CBUUID] ?? []
        }
        let known = owner(peripheral) != nil
        guard let item = scanRound.see(peripheral.identifier,device:peripheral,
                     name:info[CBAdvertisementDataLocalNameKey] as? String,cached:peripheral.name,
                     services:services.map(\.uuidString),rssi:RSSI.intValue,round:round,known:known) else { return }
        if item.id == scanRound.target?.id,!closing.contains(item.id) {
            endScan()
            open(item,heart:item.heart)
        } else { changed() }
    }

    private func request(_ id:UUID,name:String,heart:Bool) -> Bool {
        guard available,!pending(heart),!closing.contains(id),links[heart]?.item.id != id,
              links[!heart]?.item.id != id,attempts[!heart]?.id != id else { return false }
        if scanRound.target == nil { endScan() }
        if links[heart] != nil { disconnect(heart) }
        issues.removeValue(forKey:heart)
        if !heart { lastEquipmentRequest = id }
        attempts[heart] = ConnectionAttempt(id:id,name:name,started:millis())
        return true
    }

    func reconnect(_ id:UUID,name:String,heart:Bool) {
        guard request(id,name:name,heart:heart) else { return }
        startScan(target:.init(id:id,name:name,heart:heart))
    }

    func connect(_ item:Nearby,heart:Bool) {
        guard request(item.id,name:item.name,heart:heart) else { return }
        open(item,heart:heart)
    }

    private func useCached(_ target:ScanRound<CBPeripheral>.Request) {
        guard attempts[target.heart]?.id == target.id else { return }
        guard let peripheral = manager?.retrievePeripherals(withIdentifiers:[target.id]).first else {
            disconnect(target.heart,issue:.failed)
            return
        }
        open(Nearby(id:target.id,peripheral:peripheral,hints:DiscoveryHints(),rssi:-127,
                    name:target.name,heart:target.heart),heart:target.heart)
    }

    private func open(_ item:Nearby,heart:Bool) {
        guard let request = attempts[heart],request.id == item.id,links[heart] == nil else { return }
        guard let manager,manager.state == .poweredOn,!closing.contains(item.id),
              request.expires > millis(),links[!heart]?.item.id != item.id else {
            disconnect(heart,issue:request.expires <= millis() ? .timedOut : .failed)
            return
        }
        let link = Link(item,heart:heart,radio:self)
        channels[heart] = SensorPackets()
        links[heart] = link
        status = "idle"
        begin(.connecting,link)
        manager.connect(item.peripheral)
        changed()
    }

    func begin(_ phase:ConnectionAttempt.Phase,_ link:Link) {
        guard link.current,let delay = attempts[link.heart]?.enter(phase,at:millis()),
              let ticket = attempts[link.heart]?.ticket else { return }
        event((link.heart ? "hr-" : "eq-")+String(describing:phase))
        if phase == .discovery || phase == .setup { changed() }
        DispatchQueue.main.asyncAfter(deadline:.now()+Double(delay)/1000) { [weak self,weak link] in
            guard let self,let link,link.current,self.attempts[link.heart]?.ticket == ticket else { return }
            self.event("connection-timeout",endpoint:String(describing:phase))
            link.fail(.timedOut)
        }
    }

    func connected(_ link:Link) {
        guard link.current else { return }
        attempts.removeValue(forKey:link.heart)
    }

    func failed(_ link:Link,issue:ConnectionAttempt.Issue) {
        guard link.current else { return }
        let heart = link.heart
        guard available,attempts[heart]?.recover(at:millis()) == true,let ticket = attempts[heart]?.ticket else {
            disconnect(heart,issue:issue)
            return
        }
        closeTransport(heart)
        event(heart ? "hr-retry" : "eq-retry")
        changed()
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { [weak self] in
            guard let self,let attempt = self.attempts[heart],attempt.ticket == ticket else { return }
            guard self.available,attempt.expires > millis() else {
                self.disconnect(heart,issue:attempt.expires <= millis() ? .timedOut : .failed)
                return
            }
            self.startScan(target:.init(id:attempt.id,name:attempt.name,heart:heart))
        }
    }

    private func closeTransport(_ heart:Bool) {
        guard let link = links.removeValue(forKey:heart) else { return }
        let peripheral = link.item.peripheral
        peripheral.delegate = nil
        if peripheral.state != .disconnected {
            closing.insert(link.item.id)
            manager?.cancelPeripheralConnection(peripheral)
        }
    }

    func disconnect(_ heart:Bool,issue:ConnectionAttempt.Issue? = nil) {
        guard links[heart] != nil || pending(heart) else { return }
        attempts.removeValue(forKey:heart)
        if scanRound.target?.heart == heart { endScan() }
        closeTransport(heart)
        issues[heart] = issue
        event((heart ? "hr-" : "eq-")+(issue?.rawValue ?? "disconnected"))
        changed()
    }

    private func owner(_ p: CBPeripheral) -> Link? { links.values.first { $0.item.peripheral === p } }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager,let link = owner(peripheral) else { central.cancelPeripheralConnection(peripheral); return }
        guard peripheral.delegate !== link else { return }
        begin(.discovery,link)
        peripheral.delegate = link
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard central === manager else { return }
        if closing.remove(p.identifier) != nil { return }
        owner(p)?.fail()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard central === manager else { return }
        if closing.remove(p.identifier) != nil { return }
        if let link = owner(p) {
            if link.ready { disconnect(link.heart,issue:.failed) } else { failed(link,issue:.failed) }
        }
    }
}

final class Link: NSObject, CBPeripheralDelegate {
    let item: Nearby
    // Connections to the same peripheral still have distinct lifetimes.
    let connectionID = UUID()
    let heart: Bool
    weak var radio: Radio?
    var current: Bool { radio?.links[heart] === self }
    var ready:Bool { subscriptions.ready }
    private(set) var decoder: AppleDecoder?
    private enum SetupStep {
        case read(CBCharacteristic)
        case subscribe(CBCharacteristic)
    }
    private var services = [CBService]()
    private var discovering: CBService?
    private var setup = [SetupStep]()
    private var activeStep: SetupStep?
    private var delayed = [SetupStep]()
    private var setupStarted:Int64 = 0
    private var motionAt: Int64?
    private var subscriptions = MeasurementSubscriptions<ObjectIdentifier>()
    private var endpoints = Set<ObjectIdentifier>()
    private var savedType:String?
    private func rememberIdentity() {
        let type = heart ? "HEART" : decoder?.equipment ?? "UNKNOWN"
        guard ready,current,type != savedType else { return }
        savedType = type
        radio?.remember(item,heart,type)
    }
    var pulse: Int? {
        guard current,ready else { return nil }
        return decoder?.pulse(now:millis())?.intValue
    }
    func clearUser() {
        cancelLevel()
        motionAt = nil
        lastReportedLevel = nil
        commanded = nil
        decoder?.clearUser()
    }
    var receivingMotion:Bool {
        current && subscriptions.receivingMotion(heart:heart,last:motionAt,now:millis())
    }
    init(_ item: Nearby, heart: Bool, radio: Radio) {
        self.item = item
        self.heart = heart
        self.radio = radio
    }
    func fail(_ issue:ConnectionAttempt.Issue = .failed) { if current { radio?.failed(self,issue:issue) } }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard current else { return }
        guard error == nil, let services = p.services else { fail(); return }
        let ids = services.map { $0.uuid.uuidString.lowercased() }
        let decoder = AppleDecoder(name:item.name, discovered:ids.joined(separator:","))
        self.decoder = decoder
        let relevant: Set<String>
        if heart { relevant = ["180d"] }
        else {
            switch decoder.family {
            case "V1": relevant = ["ffe0","fff0","ffc0"]
            case "V2": relevant = ["8800","8900","8a00","180a","180d","180f"]
            case "FTMS": relevant = ["1826","180a","180d","180f"]
            case "HUANTONG": relevant = ["fff0"]
            default: fail(); return
            }
        }
        self.services = services.filter { relevant.contains($0.uuid.uuidString.lowercased()) }
        discoverNext()
    }

    private func discoverNext() {
        if services.isEmpty {
            discovering = nil
            guard !subscriptions.required.isEmpty else { fail(.subscriptions); return }
            radio?.begin(.setup,self)
            setupStarted = millis()
            advance()
        } else {
            let next = services.removeFirst()
            discovering = next
            item.peripheral.discoverCharacteristics(nil,for:next)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard current, service === discovering else { return }
        guard error == nil, let chars = service.characteristics, let decoder else { fail(); return }
        let id = service.uuid.uuidString.lowercased()
        for c in chars {
            let key = c.uuid.uuidString.lowercased()
            if !heart {
                let allowed = ["ffe3":"ffe0","880f":"8800","88ff":"8800","2ad9":"1826","fff2":"fff0"]
                if allowed[key] == id,!c.properties.intersection([.write,.writeWithoutResponse]).isEmpty {
                    if writers[key] == nil && !blocked.contains(key) { writers[key] = c }
                    else { writers.removeValue(forKey:key);blocked.insert(key) }
                }
                if id == "8900",key == "8902",c.properties.contains(.read) {
                    foldReader = c
                    endpoints.insert(ObjectIdentifier(c))
                }
            }
            let notify = !c.properties.intersection([.notify,.indicate]).isEmpty
            let actions: Int32 = heart ? (key == "2a37" && notify ? 6 : 0) :
                decoder.setup(service:id,key:key,readable:c.properties.contains(.read),subscribable:notify)
            guard actions != 0 else { continue }
            endpoints.insert(ObjectIdentifier(c))
            if actions & 1 != 0 { setup.append(.read(c)) }
            if actions & 2 != 0 {
                subscriptions.register(ObjectIdentifier(c),actions:actions)
                if decoder.delayedSubscription && key == "ffe4" { delayed.append(.subscribe(c)) }
                else { setup.append(.subscribe(c)) }
            }
        }
        discoverNext()
    }

    // Serialize GATT setup. Only expose control after all mandatory subscriptions succeed.
    private func advance() {
        guard current else { return }
        activeStep = setup.isEmpty ? nil : setup.removeFirst()
        switch activeStep {
        case .read(let c):
            item.peripheral.readValue(for:c)
            return
        case .subscribe(let c):
            item.peripheral.setNotifyValue(true, for:c)
            return
        case nil: break
        }
        if !delayed.isEmpty {
            setup = delayed
            delayed = []
            let delay = max(0,2000-(millis()-setupStarted))
            DispatchQueue.main.asyncAfter(deadline:.now()+Double(delay)/1000) { [weak self] in self?.advance() }
            return
        }
        guard subscriptions.finish() else { fail(.subscriptions);return }
        radio?.connected(self)
        radio?.event(heart ? "hr-ready" : "eq-ready")
        rememberIdentity()
        if !heart, decoder?.family == "HUANTONG", huantongReady { send(.weight) }
        radio?.changed()
    }

    private func nextStep() {
        activeStep = nil
        DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { [weak self] in self?.advance() }
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard current,p === item.peripheral else { return }
        let expected:Bool
        if case .subscribe(let value) = activeStep { expected = value === c } else { expected = false }
        let success = c.isNotifying && error == nil
        subscriptions.update(ObjectIdentifier(c),success:success,expected:expected)
        if subscriptions.failed { fail(.subscriptions);return }
        guard expected else { return }
        if c === writers["2ad9"] { responseReady = success }
        if c.uuid.uuidString.lowercased() == "fff1" { huantongReady = success }
        nextStep()
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        defer {
            if case .read(let expected) = activeStep, expected === c { nextStep() }
        }
        guard current,p === item.peripheral,endpoints.contains(ObjectIdentifier(c)) else { return }
        if c === foldReader, error != nil || c.value == nil {
            foldState.receive(nil)
            radio?.changed()
            return
        }
        guard error == nil,let data = c.value,let decoder else { return }
        let now = millis()
        let key = c.uuid.uuidString.lowercased()
        if c === writers["2ad9"] {
            radio?.packet(data,parsed:operation != nil,heart:false,endpoint:key)
            operation?.receipt.receive(data)
            resolve()
            return
        }
        var valid = false
        defer { radio?.packet(data,parsed:valid,heart:heart,endpoint:key) }
        if heart {
            guard key == "2a37" else { return }
            valid = decoder.input(key:key,bytes:bytes(data),now:now)
        } else {
            let parsed = decoder.input(key:key, bytes:bytes(data), now:now)
            if decoder.revoked {
                unlocked = false
                cancelLevel()
                lastReportedLevel = nil
                commanded = nil
                radio?.changed()
            }
            if c === foldReader {
                foldState.receive(data)
                radio?.changed()
            }
            guard parsed else { return }
            valid = true
            rememberIdentity()
            if subscriptions.required.contains(ObjectIdentifier(c)) {
                motionAt = now
                radio?.measurement()
            }
            if let reading = decoder.freshLevel {
                lastReportedLevel = reading.doubleValue
                radio?.feedback(reading.doubleValue)
            }
            if weightSent { beginPeriodicWrites() }
        }
    }

    func packet() -> Metrics? {
        guard receivingMotion else { return nil }
        return decoder?.reading(now:millis())
    }

    // Intent and endpoint belong to this Link only. Keep cancelled operations
    // in flight until their own callbacks arrive. A late write must not complete
    // an operation for a different user, stage or peripheral.
    private enum Intent:Equatable {
        case weight, heartbeat, level(Double), status(Int)
    }
    private struct Operation {
        let id = UUID()
        let generation:Int
        let intent:Intent
        let preflight:Bool
        let destination:CBCharacteristic
        var receipt:WriteReceipt
    }
    private var writeGeneration = 0
    private var operation:Operation?
    private var queuedStatus:Int?
    private var unlocked = false
    private(set) var nextLevelAt:Int64 = 0
    private var cadence = HuanTongSchedule()
    var syncInterrupted:Bool { cadence.interrupted }
    func acknowledgeSyncGap() { cadence.acknowledge() }
    private var weightSent = false
    private var responseReady = false
    private var huantongReady = false
    private(set) var commanded:Double?
    // Used only as the starting point for adjustment. Expiry of a live field
    // must not look like a return to minimum, or trigger another automatic step.
    private var lastReportedLevel:Double?
    var adjustmentBase:Double? { decoder?.feedbackExpected == true ? lastReportedLevel : commanded }
    private var writers = [String:CBCharacteristic]()
    private var blocked = Set<String>()
    private var foldReader:CBCharacteristic?
    private(set) var foldState = FoldReadback.idle
    var diagnosis:String {
        let age = motionAt.map { String(millis()-$0) } ?? "-"
        let range = scale.map { "\($0.minimum)..\($0.maximum) step=\($0.increment)" } ?? "-"
        return "ready=\(ready) protocol=\(decoder?.family ?? "-") type=\(heart ? "HEART" : decoder?.equipment ?? "-") " +
            "subscriptions=\(subscriptions.required.count) lastMotionAgeMs=\(age) writable=\(canWrite) range=\(range)"
    }

    private var controlKey:String? {
        switch decoder?.family {
        case "V1": return "ffe3"
        case "V2": return "880f"
        case "FTMS": return "2ad9"
        case "HUANTONG": return "fff2"
        default: return nil
        }
    }
    private var transport:Bool {
        guard current,ready,!heart,let decoder,decoder.healthy,
              let controlKey,writers[controlKey] != nil else { return false }
        if decoder.family == "V2" { return writers["88ff"] != nil }
        if decoder.family == "HUANTONG" { return weightSent && huantongReady }
        return !decoder.requiresResponse || responseReady
    }
    var scale:ResistanceScale? {
        guard transport,let decoder,decoder.allowsLevel,let range = decoder.levels else { return nil }
        return ResistanceScale(minimum:range.min,maximum:range.max,increment:range.increment)
    }
    var acceptsLevel:Bool {
        scale != nil && operation == nil && queuedStatus == nil && !foldState.pending &&
            (receivingMotion || decoder?.family == "V1" || decoder?.family == "V2")
    }
    var canWrite:Bool { acceptsLevel && millis() >= nextLevelAt }
    func cancelLevel() {
        if case .level = operation?.intent { writeGeneration += 1 }
    }
    func setLevel(_ level:Double) {
        guard canWrite,scale?.contains(level) == true else { radio?.sent(false); return }
        nextLevelAt = millis() + ManualLevels.gap
        if decoder?.family == "HUANTONG" {
            // As on Android, accept the local setpoint once. Only the periodic
            // transport writes FFF2. This is never an equipment reading.
            complete(.level(level),decoder?.target(level:level) != nil)
        } else { send(.level(level)) }
    }
    func training(_ status:Int) {
        guard transport,decoder?.statusCommand(status:Int32(status)) != nil else { return }
        if operation != nil { queuedStatus = status; return }
        send(.status(status))
    }
    private func beginPeriodicWrites() {
        guard cadence.due == nil,weightSent,decoder?.family == "HUANTONG",scale != nil else { return }
        cadence.start(at:millis())
        scheduleWrite()
    }
    private func scheduleWrite() {
        guard current,ready,let due = cadence.due else { return }
        let delay = max(0,due-millis())
        DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(Int(delay))) { [weak self] in
            guard let self,self.current,self.ready,self.cadence.due == due else { return }
            let now = millis()
            let available = self.operation == nil && self.scale != nil
            let interrupted = self.syncInterrupted
            let sendNow = self.cadence.tick(at:now,available:available)
            if self.syncInterrupted && !interrupted {
                self.radio?.event("huantong-gap",endpoint:"lateMs=\(now-due)")
                self.radio?.changed()
            }
            if sendNow { self.send(.heartbeat) }
            self.scheduleWrite()
        }
    }
    private func send(_ intent:Intent) {
        guard current,ready,operation == nil,let decoder,decoder.healthy,let key = controlKey else { return }
        var destination = key
        let preflight = (key == "880f" || key == "2ad9") && !unlocked
        let payload:KotlinByteArray?
        if preflight {
            if key == "880f" { destination = "88ff" }
            payload = decoder.prerequisite()
        } else {
            switch intent {
            case .weight: payload = decoder.initializeWeight(kg:Int32(radio?.weight() ?? 70))
            case .heartbeat: payload = decoder.target(level:commanded ?? 1)
            case .level(let value): payload = decoder.target(level:value)
            case .status(let status): payload = decoder.statusCommand(status:Int32(status))
            }
        }
        guard let payload,let c = writers[destination],payload.size > 0 else {
            complete(intent,false)
            return
        }
        let data = Data((0..<payload.size).map { UInt8(bitPattern:payload.get(index:$0)) })
        let op = Operation(generation:writeGeneration,intent:intent,preflight:preflight,destination:c,
                           receipt:WriteReceipt(opcode:decoder.requiresResponse ? data.first : nil))
        let response = c.properties.contains(.write)
        guard response || item.peripheral.canSendWriteWithoutResponse else { complete(intent,false);return }
        operation = op
        radio?.event("tx",endpoint:destination)
        let redact:Bool
        if case .weight = intent { redact = true } else { redact = false }
        radio?.packet(data,parsed:true,heart:false,endpoint:destination,tx:true,redact:redact)
        item.peripheral.writeValue(data,for:c,type:response ? .withResponse : .withoutResponse)
        if !response { operation?.receipt.acknowledge(true);resolve() }
        DispatchQueue.main.asyncAfter(deadline:.now()+8) { [weak self] in
            guard let self,self.current,self.operation?.id == op.id else { return }
            if case .level = intent,op.generation == self.writeGeneration { self.radio?.sent(false) }
            self.radio?.event("timeout",endpoint:destination)
            self.fail()
        }
    }
    private var waitingGap = false
    private func resolve() {
        guard !waitingGap,current,let op = operation,let ok = op.receipt.result else { return }
        operation = nil
        if op.generation == writeGeneration {
            if ok && op.preflight {
                unlocked = true
                // A stage change or pause during unlock must cancel the second write.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { [weak self] in
                    guard let self,self.current,self.operation?.id == op.id else { return }
                    self.operation = nil
                    self.waitingGap = false
                    if self.writeGeneration != op.generation { self.drainStatus();return }
                    guard self.transport else { self.complete(op.intent,false);return }
                    self.send(op.intent)
                }
                operation = op
                waitingGap = true
                return
            }
            complete(op.intent,ok)
        } else { drainStatus() }
    }
    private func complete(_ intent:Intent,_ ok:Bool) {
        switch intent {
        case .weight:
            weightSent = ok
            if ok { commanded = 1; beginPeriodicWrites() }
            else { radio?.event("huantong-init-failed") }
        case .heartbeat:
            cadence.result(ok)
            if !ok { radio?.event("huantong-periodic-failed") }
        case .level(let level):
            if ok,decoder?.feedbackExpected == false {
                commanded = level
                decoder?.confirmSetpoint(level:level)
            }
            radio?.sent(ok)
        case .status:
            if !ok { radio?.event("status-failed") }
        }
        drainStatus()
        radio?.changed()
    }
    private func drainStatus() {
        if let status = queuedStatus { queuedStatus = nil; training(status) }
    }
    func peripheral(_ p:CBPeripheral,didWriteValueFor c:CBCharacteristic,error:Error?) {
        guard current,p === item.peripheral,c === operation?.destination else { return }
        operation?.receipt.acknowledge(error == nil)
        resolve()
    }

    var canRefreshFold:Bool {
        current && ready && decoder?.foldReported == true && foldReader != nil &&
            !foldState.pending && operation == nil && queuedStatus == nil
    }
    func refreshFold(inUse:Bool) {
        let available = canRefreshFold && !inUse
        guard let c = foldReader,let token = foldState.start(available:available) else { return }
        item.peripheral.readValue(for:c)
        radio?.changed()
        DispatchQueue.main.asyncAfter(deadline:.now()+8) { [weak self] in
            guard let self,self.current,self.foldState == .reading(token) else { return }
            self.foldState.expire(token)
            self.radio?.changed()
        }
    }

}


extension Reading {
    static func decode(_ m: Metrics) -> Reading {
        return Reading(cadence:m.cadence?.doubleValue, resistance:m.resistance?.doubleValue,
            speed:m.speedMps?.doubleValue, heart:m.heartBpm?.intValue, watts:m.powerW?.doubleValue,
            estimated:m.powerEstimated, strokes:m.strokes?.intValue, incline:m.inclinePercent?.doubleValue,
            stepRate:m.stepRate?.doubleValue, distance:m.distanceM?.doubleValue, calories:m.caloriesKcal?.doubleValue,
            stride:m.strideM?.doubleValue, force:m.forceN?.doubleValue, steps:m.stepCount?.intValue,
            targetCadence:m.targetCadence?.doubleValue, jumps:m.jumpCount?.intValue, continuousJumps:m.continuousJumps?.intValue,
            interruptions:m.jumpInterruptions?.intValue, repetitions:m.repetitions?.intValue, load:m.loadKg?.doubleValue,
            deviceSeconds:m.deviceDurationSec?.intValue, dumbbellFew:m.dumbbellFewActions?.intValue,
            dumbbellNumber:m.dumbbellActionNumber?.intValue, distanceEstimated:m.distanceEstimated,
            motionMs:m.cumulativeMotionMs?.intValue)
    }
}
