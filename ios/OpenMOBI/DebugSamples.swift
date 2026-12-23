#if DEBUG
import CryptoKit
import SwiftUI

// These IDs and calendar slots are shared with Android's DebugDataset v1.
// Name-based UUIDs here are identifiers only.
struct DebugSamples {
    struct Entry {
        let key: String
        let user: Int?
        let mi: Int
        let slot: Int
        var dense = false
        var boundary: Int?
        var id: UUID { DebugSamples.id(key) }
    }
    static func id(_ key:String) -> UUID {
        var bytes = Array(Insecure.MD5.hash(data:Data(("OpenMOBI/debug-samples/v1/" + key).utf8)))
        bytes[6] = (bytes[6] & 15) | 48
        bytes[8] = (bytes[8] & 63) | 128
        return UUID(uuid:(bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
                          bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }
    static let users = (0..<4).map { id("user/\($0)").uuidString.lowercased() }
    static let entries: [Entry] = {
        var rows = [Entry]()
        for u in 0...2 {
            for (i,m) in machines.enumerated() {
                for n in 0..<36 {
                    rows.append(Entry(key:"base/\(u)/\(m)/\(n)",user:u,mi:i,slot:n,dense:u == 0 && n < 2))
                }
            }
        }
        for (i,m) in machines.enumerated() {
            for n in 0..<12 { rows.append(Entry(key:"removed/\(m)/\(n)",user:3,mi:i,slot:n*3+1)) }
        }
        for (i,m) in machines.enumerated() {
            for n in 0..<6 { rows.append(Entry(key:"unassigned/\(m)/\(n)",user:nil,mi:i,slot:n*6+2)) }
        }
        for u in 0...2 {
            for n in 0..<8 { rows.append(Entry(key:"boundary/\(u)/\(n)",user:u,mi:(u+n)%6,slot:n,boundary:n)) }
        }
        return rows
    }()
    static let ids = Set(entries.map(\.id))
    // Android DebugSampleStore.info uses the earliest sample start and the
    // latest sample end, inclusive to a millisecond. Ordinary demo recordings
    // within that range stay visible, but they never become cleanup targets.
    static func historyRange(_ records:[Workout]) -> DateInterval? {
        let builtIn = records.filter { $0.demo && ids.contains($0.id) && $0.end != nil }
        guard let start = builtIn.map(\.start).min(),let end = builtIn.compactMap(\.end).max(),
              end >= start else { return nil }
        return DateInterval(start:start,end:end.addingTimeInterval(0.001))
    }
    struct State: Codable {
        var anchor: Date?
        var zone: String?
        var removed = [String:Int]()
    }
    struct Preview: Equatable {
        let ids: Set<UUID>
        let remove: Set<String>
        let keep: Set<String>
        let fingerprint: [String]
    }
    let anchor: Date
    let calendar: Calendar
    let month: Date
    let names: [String]
    // Android's session keys and comparison of UTC strings are case and
    // format sensitive. Instant.toString omits a zero fraction.
    private func instant(_ date: Date) -> String {
        let ms = Int((date.timeIntervalSince1970 * 1000).rounded())
        let fraction = (ms % 1000 + 1000) % 1000
        let seconds = Date(timeIntervalSince1970:Double((ms - fraction) / 1000)).ISO8601Format()
        return fraction == 0 ? seconds : seconds.dropLast() + String(format:".%03dZ",fraction)
    }
    init(anchor:Date,zone:TimeZone,names:[String]) {
        self.anchor = anchor
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = zone
        self.calendar = cal
        self.month = cal.dateInterval(of:.month,for:anchor)!.start
        self.names = names
    }
    var profiles: [Profile] {
        let start = calendar.date(byAdding:.month,value:-36,to:month)!
        return Self.users.enumerated().map { index, id in
            Profile(id:id,name:names[index],weight:Double(58+index*9),
                    createdAt:Int(start.timeIntervalSince1970*1000),
                    removedAt:index == 3 ? Int((anchor.timeIntervalSince1970*1000).rounded()) : nil)
        }
    }
    // Dataset v1 uses sin(t * π * 4) rounded to binary64 before scaling.
    // libm on the two platforms can choose adjacent values. Carry the low
    // part of each Taylor term on this bounded interval so merging samples
    // generated independently does not produce false conflicts.
    private struct SampleNumber {
        let high:Double
        let low:Double
        init(_ h:Double,_ l:Double = 0) {
            high = h + l
            low = (h - high) + l
        }
        static func + (a:Self,b:Self) -> Self {
            let s = a.high + b.high
            let d = s - a.high
            let error = (a.high - (s - d)) + (b.high - d)
            return Self(s,error + (a.low + b.low))
        }
        static func * (a:Self,b:Double) -> Self {
            let p = a.high * b
            return Self(p,(-p).addingProduct(a.high,b) + a.low * b)
        }
        static func / (a:Self,b:Double) -> Self {
            let q = a.high / b
            return Self(q,(a.high.addingProduct(-q,b) + a.low) / b)
        }
    }
    static func wave(_ fraction:Double) -> Double {
        let x = fraction * Double.pi * 4
        var term = SampleNumber(x)
        var sum = term
        for k in 1...40 {
            term = term * (-x) * x / Double(2*k*(2*k+1))
            sum = sum + term
            if abs(term.high) < 1e-28 { break }
        }
        return sum.high * 3
    }

    func fixture(_ entry:Entry) -> (Workout,[Point]) {
        let u = entry.user ?? 4
        let mi = entry.mi
        let slot = entry.slot
        let m = machines[mi]
        let duration = entry.boundary == 7 ? 12 : (8+(u*5+mi*3+slot)%22)*60
        let first = calendar.dateInterval(of:.year,for:month)!.start
        let previous = calendar.date(byAdding:.month,value:-1,to:month)!
        func moment(_ date:Date,_ day:Int,_ hour:Int,_ minute:Int = 0) -> Date {
            let shifted = calendar.date(byAdding:.day,value:day,to:date)!
            return calendar.date(bySettingHour:hour,minute:minute,second:0,of:shifted)!
        }
        var start: Date
        switch entry.boundary {
        case 0: start = moment(first,-1,23,10)
        case 1: start = moment(first,0,8)
        case 2: start = moment(month,-1,22)
        case 3: start = moment(previous,0,8)
        case 4,5: start = moment(previous,17,entry.boundary == 4 ? 8 : 19,u*5)
        case 6,7: start = anchor.addingTimeInterval(-Double(duration+60+u*180))
        default: start = moment(calendar.date(byAdding:.month,value:slot-36,to:month)!,4+(u*3+mi)%20,9+u,mi*7)
        }
        if start.addingTimeInterval(Double(duration)) > anchor { start = anchor.addingTimeInterval(-Double(duration+60)) }
        let speeds: [Double?] = [1.2,4,2.1,2.3,nil,nil]
        let speed = speeds[mi].map { $0 + (Double(u)*0.09 + Double(slot)*0.006) }
        let calories = Double(duration)/60 * (3.5+Double(u)*0.6+Double(mi)*0.2)
        let estimate = (slot+u)%4 == 0
        let device = "Debug sample v1 / \(m) / \(entry.key)"
        var w = Workout(device:device,machine:m,family:"DEMO",staged:false,id:entry.id,start:start,zone:calendar.timeZone.identifier)
        let end = start.addingTimeInterval(Double(duration))
        w.end = end
        w.originalStart = instant(start)
        w.originalEnd = instant(end)
        w.importedID = entry.id.uuidString.lowercased()
        w.importedPlanID = ""
        w.identityVersion = entry.user == nil ? 0 : 1
        w.elapsed = duration * 1000
        w.distance = speed.map { $0 * Double(duration) }
        w.calories = calories
        w.estimatedCalories = estimate
        w.estimatedDistance = estimate && mi == 0
        w.status = entry.boundary == 7 || slot%11 == 7 ? "interrupted" : "completed"
        w.energyModel = estimate ? "met" : ""
        w.weight = Double(58+u*9)
        w.met = 5
        w.owner = entry.user.map { Self.users[$0] }
        w.startedUser = w.owner
        w.startedName = entry.user.map { names[$0] }
        w.weightSource = w.owner == nil ? "legacy" : "user"
        w.metSource = "default"
        w.capabilities = #"{"version":1,"machine":"\#(m)","protocol":"DEMO","model":"Debug sample","evidence":"offline-v1","resistanceWrite":"unsupported","speedWrite":"unsupported","inclineWrite":"unsupported"}"#
        let count = entry.dense ? duration+1 : 60
        var points = [Point]()
        for i in 0..<count {
            let elapsed = entry.dense ? i*1000 : i*duration*1000/59
            let fraction = Double(elapsed)/Double(duration*1000)
            let wave = Self.wave(fraction)
            let gap = (count/3..<(count/3+max(1,count/24))).contains(i)
            var r = Reading()
            if (u+slot)%5 != 0 && !gap { r.heart = Int(Double(105+u*4+mi*3) + wave) }
            r.calories = calories*fraction
            r.deviceSeconds = elapsed/1000
            r.distance = w.distance.map { $0*fraction }
            if !gap { r.speed = speed }
            switch mi {
            case 0,1:
                if !gap {
                    r.cadence = Double(48+u*4) + Double(slot)*0.15 + wave
                    r.resistance = Double(3+u+slot%8)
                    r.watts = Double(65+u*12) + wave*2
                }
                r.estimated = estimate
            case 2:
                if !gap {
                    r.cadence = Double(21+u)+wave/3
                    r.force = Double(145+u*12)+wave
                    r.watts = Double(90+u*10)+wave
                }
                r.strokes = Int(Double(duration*(21+u))/60*fraction)
            case 3:
                if !gap {
                    r.stepRate = Double(145+u*5)+wave
                    r.incline = Double(slot%5)
                    r.stride = 0.75+Double(u)*0.03
                }
                r.steps = Int(Double(duration*(145+u*5))/60*fraction)
            case 4:
                if !gap { r.cadence = Double(95+u*7)+wave }
                let jumps = Int(Double(duration*(95+u*7))/60*fraction)
                r.jumps = jumps
                r.continuousJumps = min(120+u*20,jumps)
                r.interruptions = Int(fraction * Double(2+slot%4))
            default:
                r.repetitions = Int(Double(duration/12)*fraction)
                if !gap && slot%4 != 1 { r.load = Double(4+u*2) }
            }
            points.append(Point(id:elapsed,value:r))
        }
        return (w,points)
    }
}
#endif

#if DEBUG
extension History {
    private func demoState() throws -> DebugSamples.State {
        try db.execute("CREATE TABLE IF NOT EXISTS demo_state(id INTEGER PRIMARY KEY CHECK(id=1),body BLOB NOT NULL)")
        var result = DebugSamples.State()
        try db.execute("SELECT body FROM demo_state WHERE id=1") {
            result = try JSONDecoder().decode(DebugSamples.State.self,from:$0.data())
        }
        return result
    }
    private func saveDemoState(_ state:DebugSamples.State) throws {
        try db.execute("INSERT OR REPLACE INTO demo_state(id,body) VALUES(1,?)",[.bytes(try JSONEncoder().encode(state))])
    }

    func loadSamples(names:[String],at date:Date = Date(),zone:TimeZone = .current,
                     progress:(Int)->Void = { _ in }) throws {
        try db.transaction {
            guard names.count == 4, try db.count("SELECT count(*) FROM sessions WHERE ended IS NULL") == 0 else {
                throw UserLibrary.Problem.locked
            }
            var state = try demoState()
            if state.anchor == nil { state.anchor = date; state.zone = zone.identifier }
            guard let anchor = state.anchor, let tz = state.zone.flatMap(TimeZone.init(identifier:)) else {
                throw UserLibrary.Problem.invalid
            }
            let source = DebugSamples(anchor:anchor,zone:tz,names:names)
            var lib = try library()
            for (i,p) in source.profiles.enumerated() {
                if let index = lib.profiles.firstIndex(where:{ $0.id == p.id }) {
                    let existing = lib.profiles[index]
                    guard !existing.deleted else { throw UserLibrary.Problem.stale }
                    if i < 3, let stamp = existing.removedAt, state.removed[p.id] == stamp {
                        guard !lib.available.contains(where:{ $0.normalized == existing.normalized }) else { throw UserLibrary.Problem.duplicate }
                        try lib.restore(p.id)
                    }
                } else {
                    guard !lib.available.contains(where:{ $0.normalized == p.normalized }) else { throw UserLibrary.Problem.duplicate }
                    lib.profiles.append(p)
                }
            }
            let existing = Dictionary(uniqueKeysWithValues:try list().map { ($0.id,$0) })
            let write = try db.prepare("INSERT INTO samples VALUES(?,?,?)")
            let encoder = JSONEncoder()
            for (i,entry) in DebugSamples.entries.enumerated() {
                try Task.checkCancellation()
                let (w,points) = source.fixture(entry)
                var stored = [Int:Reading]()
                if let old = existing[w.id] {
                    guard old.demo, old.family == "DEMO", old.device == w.device, old.machine == w.machine, old.start == w.start,
                          old.end == w.end, old.zone == w.zone, old.elapsed == w.elapsed, old.status == w.status,
                          old.distance == w.distance, old.calories == w.calories else { throw UserLibrary.Problem.stale }
                    try forEachPoint(old) { stored[$0.id] = $0.value }
                } else { try writeHeader(w,body:encoder.encode(w)) }
                let key = Database.Value.text(w.id.uuidString)
                for point in points {
                    if let value = stored.removeValue(forKey:point.id) {
                        guard value == point.value else { throw UserLibrary.Problem.stale }
                    } else {
                        try write.run([key,.number(point.id),.bytes(try encoder.encode(point))])
                    }
                }
                guard stored.isEmpty else { throw UserLibrary.Problem.stale }
                if i%10 == 0 { progress((i+1)*100/DebugSamples.entries.count) }
            }
            try writeLibrary(lib)
            try saveDemoState(state)
            progress(100)
        }
    }
    func samplePreview() throws -> DebugSamples.Preview {
        let sessions = try list()
        let lib = try library()
        let candidates = sessions.filter { $0.demo && DebugSamples.ids.contains($0.id) && $0.end != nil }
        let ids = Set(candidates.map(\.id))
        let profiles = lib.profiles.filter { DebugSamples.users.contains($0.id) }
        var keep = Set<String>(), remove = Set<String>()
        for p in profiles {
            let referenced = sessions.contains { s in
                !ids.contains(s.id) && (s.owner == p.id || s.startedUser == p.id || s.ownerHistory?.contains(p.id) == true)
            }
            if referenced || lib.plans.contains(where:{ $0.owner == p.id }) { keep.insert(p.id) }
            else if p.available { remove.insert(p.id) }
        }
        var fields = profiles.map { "\($0.id)/\($0.name)/\($0.removedAt ?? -1)/\($0.deleted)" }
        for s in candidates {
            fields.append([s.id.uuidString,s.status ?? "",s.owner ?? "",s.startedUser ?? "",s.ownerHistory ?? ""].joined(separator:"/"))
        }
        return DebugSamples.Preview(ids:ids,remove:remove,keep:keep,fingerprint:fields)
    }

    func clearSamples(_ expected:DebugSamples.Preview) throws {
        try db.transaction {
            guard try db.count("SELECT count(*) FROM sessions WHERE ended IS NULL") == 0,
                  try samplePreview() == expected else { throw UserLibrary.Problem.stale }
            let delete = try db.prepare("DELETE FROM sessions WHERE id=? AND ended IS NOT NULL")
            for id in expected.ids { try delete.run([.text(id.uuidString)]) }
            var state = try demoState()
            var lib = try library()
            for id in expected.remove {
                try lib.remove(id,erase:false)
                state.removed[id] = lib.profiles.first { $0.id == id }?.removedAt
            }
            if try list().allSatisfy({ !DebugSamples.ids.contains($0.id) }) { state.anchor = nil; state.zone = nil }
            try writeLibrary(lib)
            try saveDemoState(state)
        }
    }
}

struct DebugSampleControls: View {
    @EnvironmentObject private var model: TrainingModel
    let viewRecords: (DateInterval) -> Void
    @State private var opened = false
    @State private var pending: DebugSamples.Preview?
    @State private var progress: Int?
    @State private var failure: String?
    private var count: Int { model.records.filter { $0.demo && DebugSamples.ids.contains($0.id) }.count }
    private var profiles: Int { model.library.profiles.filter { DebugSamples.users.contains($0.id) }.count }
    private var locked: Bool { model.inUse || model.busy || model.readingRecords || model.selection != nil }

    var body: some View {
        DisclosureGroup(isExpanded:$opened) {
            Text(label("debug_samples_help"))
            Text(label("debug_samples_count",profiles,count)).accessibilityIdentifier("dataset-count")
            if let progress {
                ProgressView(value:Double(progress),total:100)
                Text(label("debug_samples_working",progress))
            }
            if let failure { Text(label(failure)).foregroundStyle(.red) }
            if locked && progress == nil { Text(label("debug_samples_locked")) }
            Button(label("debug_samples_load")) { run(nil) }.disabled(locked).accessibilityIdentifier("debug-load-samples")
            Button(label("debug_samples_clear"),role:.destructive) {
                do { pending = try model.store?.samplePreview() } catch { failure = "debug_samples_failed" }
            }.disabled(locked || count+profiles == 0).accessibilityIdentifier("debug-clear-samples")
            if let range = DebugSamples.historyRange(model.records) {
                Button(label("debug_samples_view")) { viewRecords(range) }.accessibilityIdentifier("debug-view-samples")
            }
        } label: {
            Text(label("debug_samples_load")).accessibilityIdentifier("dataset-options")
        }.buttonStyle(.borderless)
            .alert(label("debug_samples_clear"),isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),
                                presenting:pending) { preview in
                Button(label("confirm"),role:.destructive) { run(preview) }
                Button(label("cancel"),role:.cancel) {}
            } message: { value in
                Text(label("debug_samples_preview",value.ids.count,value.remove.count,value.keep.count))
            }
    }

    private func run(_ preview:DebugSamples.Preview?) {
        guard !locked,let store = model.store else { return }
        let root = store.root
        let names = ["a","b","c","d"].map { label("debug_user_"+$0) }
        model.managingData = true
        progress = 0
        failure = nil
        Task {
            defer { model.managingData = false; progress = nil }
            do {
                try await Task.detached(priority:.userInitiated) {
                    let db = try History(root:root)
                    if let preview { try db.clearSamples(preview) }
                    else {
                        try db.loadSamples(names:names) { percent in
                            Task { @MainActor in if model.managingData { progress = percent } }
                        }
                    }
                }.value
                model.applyLibrary(try store.library())
                try model.refreshHistory()
            } catch UserLibrary.Problem.stale { failure = "debug_samples_conflict" }
            catch UserLibrary.Problem.duplicate { failure = "user_duplicate" }
            catch { failure = "debug_samples_failed" }
        }
    }
}
#endif
