import Foundation

enum SeriesMetric:String,CaseIterable {
    case heart = "heart_rate", cadence, power, speed, resistance, steps = "step_rate", incline, stride, force, load = "load_weight", pace
    func value(_ r:Reading) -> Double? {
        switch self {
        case .heart: return r.heart.flatMap { $0 > 0 ? Double($0) : nil }
        case .cadence: return r.cadence
        case .power: return r.watts
        case .speed: return r.speed.map { $0*3.6 }
        case .resistance: return r.resistance
        case .steps: return r.stepRate
        case .incline: return r.incline
        case .stride: return r.stride
        case .force: return r.force
        case .load: return r.load
        case .pace: return r.speed.flatMap { $0 > 0 ? 500/$0 : nil }
        }
    }
    func title(_ machine:String) -> String {
        if self == .cadence && machine == "ROWER" { return label("stroke_rate") }
        if self == .cadence && machine == "JUMP_ROPE" { return label("jump_rate") }
        return label(rawValue)
    }
    func unit(_ machine:String,imperial:Bool) -> String {
        switch self {
        case .heart: return "bpm"
        case .cadence: return machine == "ROWER" ? "spm" : machine == "JUMP_ROPE" ? "/min" : "rpm"
        case .power: return "W"
        case .speed: return imperial ? "mph" : "km/h"
        case .resistance: return ""
        case .steps: return "spm"
        case .incline: return "%"
        case .stride: return imperial ? "ft" : "m"
        case .force: return "N"
        case .load: return imperial ? "lb" : "kg"
        case .pace: return "/500 m"
        }
    }
    func convert(_ x:Double,imperial:Bool) -> Double {
        if imperial && self == .stride { return 3.280839895*x }
        if imperial && self == .speed { return x/1.609344 }
        if imperial && self == .load { return x*2.204622622 }
        return x
    }
    var decimalPlaces:Int {
        switch self {
        case .stride: return 2
        case .speed,.load,.incline,.resistance: return 1
        default: return 0
        }
    }
    func format(_ x:Double?,imperial:Bool,average:Bool = false,limit:Double? = nil) -> String {
        guard let x, x.isFinite else { return "—" }
        if self == .pace {
            guard let s = Int(exactly:x.rounded(.down)),s >= 0 else { return "—" }
            return s < 3600 ? String(format:"%02ld:%02ld",s/60,s%60) :
                String(format:"%02ld:%02ld:%02ld",s/3600,s/60%60,s%60)
        }
        let roundedLevel = self == .resistance && !average
        let amount = roundedLevel ? x.rounded() : convert(x,imperial:imperial)
        let digits = roundedLevel ? 0 : decimalPlaces
        let value = displayNumber(amount,digits:digits)
        if self == .resistance, let limit, limit > 0 {
            let percentage = Int((min(limit,max(0,amount))/limit*100).rounded())
            return value+" · \(percentage)%"
        }
        return value
    }
}

struct DataMark:Identifiable {
    let id:Int
    let value:Double
    let segment:Int

    func readout(_ metric:SeriesMetric,machine:String,imperial:Bool) -> String {
        let unit = metric == .pace ? "s / 500 m" : metric.unit(machine,imperial:imperial)
        let amount = displayNumber(metric.convert(value,imperial:imperial),digits:1)
        return recordDuration(id)+" · "+amount+(unit.isEmpty ? "" : " "+unit)
    }
}

struct MetricSeries {
    private(set) var points = [DataMark]()
    private(set) var coverage = 0
    private(set) var low:Double?
    private(set) var high:Double?
    private var segment = 0
    private var gap = false
    private var total = 0.0
    private var sum = 0.0
    private var count = 0
    private var metres = 0.0
    let metric:SeriesMetric

    init(_ id:SeriesMetric) { metric = id }
    // Return a real plotted point and its own timestamp. Never interpolate a
    // disconnected sample, even when the selected coordinate is inside a gap.
    func nearest(to milliseconds:Double) -> DataMark? {
        guard milliseconds.isFinite else { return nil }
        return points.min { abs(Double($0.id)-milliseconds) < abs(Double($1.id)-milliseconds) }
    }
    var average:Double? {
        if metric == .pace { return metres > 0 ? 0.5*Double(coverage)/metres : nil }
        if coverage > 0 { return total/Double(coverage) }
        return count == 0 ? nil : sum/Double(count)
    }
    mutating func add(_ r:Reading,at ms:Int,interval:Int) {
        if metric == .pace, let speed = r.speed, speed.isFinite, speed >= 0 {
            coverage += interval
            metres += speed*Double(interval)/1000
        }
        guard let x = metric.value(r), x.isFinite else { gap = true; return }
        if gap || ms - (points.last?.id ?? 0) > 5000 { segment += 1 }
        gap = false
        if metric != .pace {
            coverage += interval
            total += x*Double(interval)
        }
        low = min(low ?? x,x)
        high = max(high ?? x,x)
        sum += x
        count += 1
        points.append(DataMark(id:ms,value:x,segment:segment))
        if points.count >= 960 { reduce() }
    }
    // Preserve both ends and both extremes of each bucket in chronological order.
    // Keep the segment id even when a gap's neighbouring points were removed.
    mutating func reduce() {
        guard points.count > 240, let first = points.first, let last = points.last else { return }
        let width = (points.count-2+118)/119
        var result = [first]
        for i in stride(from:1,to:points.count-1,by:width) {
            let group = points[i..<min(points.count-1,i+width)]
            guard let lo = group.min(by:{ $0.value < $1.value }), let hi = group.max(by:{ $0.value < $1.value }) else { continue }
            result.append(lo.id <= hi.id ? lo : hi)
            if lo.id != hi.id { result.append(lo.id < hi.id ? hi : lo) }
        }
        result.append(last)
        points = result
    }
}

struct SessionSummary {
    private(set) var metrics = Dictionary(uniqueKeysWithValues:SeriesMetric.allCases.map { ($0,MetricSeries($0)) })
    private(set) var counts = [String:Int]()
    private(set) var samples = 0
    private var previous = 0
    private(set) var estimatedPower = false
    private(set) var measuredPower = false
    private(set) var estimatedSpeed = false
    var available:[SeriesMetric] { SeriesMetric.allCases.filter { metrics[$0]?.low != nil } }
    mutating func add(_ p:Point,workout:Workout) {
        let interval = min(5000,max(0,p.id-previous))
        samples += 1
        previous = p.id
        var r = p.value
        if r.speed == nil, ["V1","V2","HUANTONG"].contains(workout.family), let rpm = r.cadence,
           (0...300).contains(rpm), ["ELLIPTICAL","BIKE"].contains(workout.machine) {
            r.speed = rpm/2.68/(workout.machine == "ELLIPTICAL" ? 4 : 1)/3.6
            estimatedSpeed = true
        }
        if r.watts != nil {
            if r.estimated { estimatedPower = true } else { measuredPower = true }
        }
        for (k,x) in [("steps_total",r.steps),("strokes",r.strokes),("jump_count",r.jumps),
                      ("continuous_jumps",r.continuousJumps),("jump_interruptions",r.interruptions),("repetitions",r.repetitions)] {
            if let x { counts[k] = max(counts[k] ?? x,x) }
        }
        for key in SeriesMetric.allCases { metrics[key]?.add(r,at:p.id,interval:interval) }
    }
    mutating func finish() { for key in SeriesMetric.allCases { metrics[key]?.reduce() } }
}

extension History {
    // Read in pages so viewing a long report cannot hold a SQLite read lock
    // across the next active workout checkpoint.
    func summary(_ workout:Workout) throws -> SessionSummary {
        var stats = SessionSummary()
        var after = -1
        let decoder = JSONDecoder()
        let query = try db.prepare("SELECT body FROM samples WHERE session=? AND elapsed>? ORDER BY elapsed LIMIT 256")
        while true {
            try Task.checkCancellation()
            let start = stats.samples
            try query.run([.text(workout.id.uuidString),.number(after)]) { row in
                let p = try decoder.decode(Point.self,from:row.data())
                guard p.id > after, p.id <= workout.elapsed else { throw CocoaError(.fileReadCorruptFile) }
                after = p.id
                stats.add(p,workout:workout)
            }
            if stats.samples-start < 256 { break }
        }
        stats.finish()
        return stats
    }
}

struct CapabilitySnapshot:Codable {
    var version = 1
    let machine:String
    let model:String
    let evidence:String
    let `protocol`:String
    var resistanceWrite:String?
    var speedWrite:String?
    var inclineWrite:String?
    var resistanceFeedback:String?
    var resistanceMin:Double?
    var resistanceMax:Double?
    var resistanceIncrement:Double?
    var units:[String:String]?
    var observed:[String:String]?

    static func capture(_ w:Workout,level:Bool,feedback:Bool,live:Reading?,scale:ResistanceScale?) throws -> String {
        // Match the Android v1 snapshot. A missing packet is recorded under
        // observed, and only a known write-only protocol rules out feedback.
        let report = w.family == "HUANTONG" ? "unsupported" : scale != nil && feedback ? "supported" : "unknown"
        var snapshot = CapabilitySnapshot(machine:w.machine,model:w.device,evidence:"OpenMOBI-ios-0.3.7",protocol:w.family,
                         resistanceWrite:level && scale != nil ? "supported" : "unknown",speedWrite:"unsupported",inclineWrite:"unsupported",
                         resistanceFeedback:report)
        if let scale { snapshot.resistanceMin = scale.minimum; snapshot.resistanceMax = scale.maximum; snapshot.resistanceIncrement = scale.increment }
        snapshot.units = ["frequency":["ROWER","TREADMILL"].contains(w.machine) ? "spm" : "rpm",
                          "speed":"m/s","incline":"percent","resistance":"level","power":"W","force":"N","load":"kg"]
        snapshot.observed = Dictionary(uniqueKeysWithValues:SeriesMetric.allCases.map {
            ($0.code,$0.value(live ?? Reading()) == nil ? "unknown" : "supported")
        })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        return String(decoding:try encoder.encode(snapshot),as:UTF8.self)
    }

    static func parse(_ w:Workout) throws -> Self? {
        guard let text = w.capabilities, !text.isEmpty else { return nil }
        let data = Data(text.utf8)
        let allowed:Set<String> = ["version","machine","model","evidence","protocol","resistanceWrite","speedWrite","inclineWrite",
                                   "resistanceFeedback","resistanceMin","resistanceMax","resistanceIncrement","units","observed"]
        let invalid = CocoaError(.fileReadCorruptFile)
        guard let obj = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              Set(obj.keys).isSubset(of:allowed) else { throw invalid }
        let v = try JSONDecoder().decode(Self.self,from:data)
        let valid = ["supported","unsupported","unknown"]
        guard v.version == 1, v.machine == w.machine, v.protocol == w.family,
              v.model.utf16.count <= 120, v.evidence.utf16.count <= 120,
              [v.resistanceWrite,v.speedWrite,v.inclineWrite,v.resistanceFeedback].compactMap({$0}).allSatisfy(valid.contains),
              (v.units ?? [:]).allSatisfy({ ["frequency","speed","incline","resistance","power","force","load"].contains($0.key) && $0.value.utf16.count <= 24 }),
              (v.observed ?? [:]).allSatisfy({ SeriesMetric.allCases.map(\.code).contains($0.key) && valid.contains($0.value) })
              else { throw invalid }
        if v.resistanceMin != nil || v.resistanceMax != nil || v.resistanceIncrement != nil {
            guard let lo = v.resistanceMin, let hi = v.resistanceMax, let step = v.resistanceIncrement,
                  lo >= 0, hi >= lo, hi <= 3276.7, step > 0 else { throw invalid }
        }
        return v
    }
}

extension SeriesMetric {
    var code:String {
        switch self {
        case .heart: return "HEART"
        case .load: return "LOAD"
        default: return rawValue.uppercased()
        }
    }
}

extension Workout {
    var captured:CapabilitySnapshot? { try? CapabilitySnapshot.parse(self) }
    var distanceApplicable:Bool { !["JUMP_ROPE","DUMBBELL","HEART"].contains(machine) }
    var reportCounts:[String] {
        switch machine {
        case "TREADMILL": return ["steps_total"]
        case "ROWER": return ["strokes"]
        case "JUMP_ROPE": return ["jump_count","continuous_jumps","jump_interruptions"]
        case "DUMBBELL": return ["repetitions"]
        default: return []
        }
    }
    var reportedMaximum:Double? {
        guard let caps = captured, caps.units?["resistance"] == "level" else { return nil }
        return caps.resistanceMax
    }
}
