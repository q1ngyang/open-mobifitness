import Foundation

let machines = ["ELLIPTICAL", "BIKE", "ROWER", "TREADMILL", "JUMP_ROPE", "DUMBBELL"]
func machineName(_ key: String) -> String {
    label("machine_" + (machines.contains(key) ? key.lowercased() : "unknown"))
}
func machineIcon(_ key: String) -> String {
    switch key {
    case "ELLIPTICAL": return "figure.elliptical"
    case "BIKE": return "figure.indoor.cycle"
    case "ROWER": return "figure.rower"
    case "TREADMILL": return "figure.run"
    case "JUMP_ROPE": return "figure.jumprope"
    case "DUMBBELL": return "dumbbell.fill"
    default: return "sensor"
    }
}
// Android's String.format rounds decimal ties away from zero. Keep this
// rule at the point of presentation, including human-readable statistics.
func displayNumber(_ value:Double, digits:Int, locale:Locale = Locale(identifier:Catalog.language),
                   trimZeros:Bool = false) -> String {
    let precision = (trimZeros ? 0 : digits)...digits
    return value.formatted(.number.precision(.fractionLength(precision))
        .rounded(rule:.toNearestOrAwayFromZero).grouping(.never).locale(locale))
}
func number(_ value: Double, _ digits: Int = 1) -> String {
    displayNumber(value,digits:digits,trimZeros:true)
}
func numeric(_ value: String) -> Double? {
    Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
}
func elapsed(_ ms: Int) -> String {
    let t = max(0,ms) / 1000
    return String(format:"%02d:%02d:%02d", t/3600, t/60%60, t%60)
}
func recordDuration(_ milliseconds:Int) -> String {
    milliseconds < 3600000 ? String(elapsed(milliseconds).dropFirst(3)) : elapsed(milliseconds)
}

func freshID() -> String { UUID().uuidString.lowercased() }

struct Bounds: Codable, Equatable {
    var mode = "OFF"
    var lower: Double?
    var upper: Double?
    var enabled: Bool { mode == "CUSTOM" }
    var modeLabel:String {
        label(mode == "FOLLOW_PLAN" ? "stage_follow" : enabled ? "stage_custom" : "stage_off")
    }
    func valid(heart: Bool = false) -> Bool {
        if !["FOLLOW_PLAN", "CUSTOM", "OFF"].contains(mode) { return false }
        if enabled && lower == nil && upper == nil { return false }
        if let lower, let upper, lower > upper { return false }
        return [lower, upper].compactMap { $0 }.allSatisfy {
            $0.isFinite && $0 >= 0 && (!heart || ($0 > 0 && $0.rounded() == $0))
        }
    }
    func resolved(_ defaults: Bounds) -> Bounds { mode == "FOLLOW_PLAN" ? defaults : self }
    func text(_ unit: String) -> String {
        guard enabled else { return label("report_ranges_off") }
        if let lower, let upper { return "\(number(lower))–\(number(upper)) " + unit }
        if let lower { return label("report_lower", number(lower) + " " + unit) }
        if let upper { return label("report_upper", number(upper) + " " + unit) }
        return "—"
    }
}

struct Stage: Identifiable, Codable, Equatable {
    var id = freshID()
    // SwiftUI and live sessions require an ID even when a legacy CSV had none.
    // Older local archives and newly authored stages have no such marker.
    var importedWithoutID: Bool?
    var archiveID: String { importedWithoutID == true ? "" : id }
    var kind = "TRAINING"
    var condition = "TIME"
    var target: Double = 300
    var percent: Int?
    var speed: Double?
    var incline: Double?
    var frequency = Bounds(mode: "FOLLOW_PLAN")
    var heart = Bounds(mode: "FOLLOW_PLAN")
    static let kinds = ["WARMUP", "TRAINING", "RECOVERY", "COOLDOWN"]
    static let conditions = ["TIME", "DISTANCE", "STROKES"]
    static func name(_ kind: String) -> String { label(kind == "TRAINING" ? "stage_training" : kind.lowercased()) }
    static func unit(_ condition: String) -> String {
        label(condition == "TIME" ? "seconds" : condition == "DISTANCE" ? "meters" : "strokes")
    }
    var description: String {
        if condition == "TIME" { return elapsed(Int(target * 1000)) }
        return number(target, 3) + " " + Self.unit(condition)
    }
    // Sharing the same profile scale makes cadence-only plans comparable to
    // the speed and resistance bars in the Android library.
    func profileHeight(defaults:Bounds) -> Double {
        let resolved = frequency.resolved(defaults)
        let target:Double
        if let percent { target = Double(percent) }
        else if let speed { target = speed * 24 }
        else if resolved.enabled, let rate = resolved.upper { target = rate * 2 }
        else { target = 20 }
        return 0.24 + min(100,max(0,target.rounded(.towardZero))) * 0.0076
    }
    func valid(_ machine: String?) -> Bool {
        guard Self.kinds.contains(kind), Self.conditions.contains(condition), target > 0, target <= 86400,
              !id.isEmpty, id.utf8.count <= 80, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              frequency.valid(), heart.valid(heart: true) else { return false }
        if let percent, !(0...100).contains(percent) || machine == "TREADMILL" { return false }
        if let speed, !(0...100).contains(speed) || machine != "TREADMILL" { return false }
        if let incline, !(-100...100).contains(incline) || machine != "TREADMILL" { return false }
        return machine == nil || condition != "STROKES" || machine == "ROWER"
    }
}

struct Program: Identifiable, Codable, Equatable {
    var id = freshID()
    var title: String
    var nameKey: String?
    var machine: String?
    var owner: String?
    var clonedFrom: String?
    var stages = [Stage()]
    var builtin = false
    var sound = false
    var vibration = false
    var frequency = Bounds()
    var heart = Bounds()
    var name: String { if builtin, let nameKey { return label(nameKey) }; return title }
    var duration: Double? {
        guard stages.allSatisfy({ $0.condition == "TIME" }) else { return nil }
        return stages.reduce(0) { $0 + $1.target }
    }
    var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.utf16.count <= 120 &&
        (1...200).contains(stages.count) && Set(stages.map(\.id)).count == stages.count &&
        (machine == nil || machines.prefix(4).contains(machine ?? "")) &&
        frequency.valid() && heart.valid(heart: true) && stages.allSatisfy { $0.valid(machine) }
    }
    func matchesImport(_ incoming: Program) -> Bool {
        if self == incoming { return true }
        // Android accepts an older copy without any stage IDs if all other
        // fields still match. A supplied ID is significant, including "legacy-0".
        guard stages.count == incoming.stages.count,
              incoming.stages.allSatisfy({ $0.archiveID.isEmpty }) else { return false }
        var original = self
        for i in stages.indices {
            original.stages[i].id = incoming.stages[i].id
            original.stages[i].importedWithoutID = true
        }
        return original == incoming
    }
    mutating func assignMissingStageIDs() {
        for i in stages.indices where stages[i].archiveID.isEmpty {
            stages[i].id = freshID()
            stages[i].importedWithoutID = nil
        }
    }
    func matches(duration filter: Int) -> Bool {
        if filter == 0 { return true }
        guard let duration else { return false }
        switch filter {
        case 1: return duration < 1200
        case 2: return (1200...2400).contains(duration)
        default: return duration > 2400
        }
    }
    func copy(for user: String, machine type: String? = nil) -> Self {
        var p = self
        p.id = freshID()
        p.title = builtin || type != nil ? name : String(label("plan_saved_copy", title).prefix(120))
        p.nameKey = nil
        p.clonedFrom = id
        p.owner = user
        p.builtin = false
        if let type {
            p.machine = type
            for i in p.stages.indices {
                p.stages[i].id = freshID()
                p.stages[i].importedWithoutID = nil
                if type == "TREADMILL" { p.stages[i].percent = nil }
            }
        }
        return p
    }
}

struct Catalog: Decodable {
    let labels: [String: [String: String]]
    let programs: [Program]
    static let shared: Catalog = {
        guard let url = Bundle.main.url(forResource: "Catalog", withExtension: "json"),
              let bytes = try? Data(contentsOf: url),
              let data = try? JSONDecoder().decode(Catalog.self, from: bytes),
              data.programs.count == 70, data.programs.allSatisfy(\.valid) else {
            return Catalog(labels: [:], programs: [])
        }
        return data
    }()
    static let languages = ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de"]
    static var override = ""
    static var language: String {
        !override.isEmpty ? override : Bundle.main.preferredLocalizations.first ?? "en"
    }
    static var bundle: Bundle {
        if !override.isEmpty, let url = Bundle.main.url(forResource: override, withExtension: "lproj") {
            return Bundle(url: url) ?? .main
        }
        return .main
    }
}
func loc(_ key: String) -> String { Catalog.bundle.localizedString(forKey: key, value: nil, table: nil) }

func demoCountNote(_ count:Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1 ? loc("oneDemoSession") : label("stats_demo_count",count)
}

func historyPageText(_ current:Int,_ pages:Int,_ count:Int) -> String {
    count == 1 ? label("pageOneRecord",current,pages) : label("page_count",current,pages,count)
}

func historyExportDetails(_ count:Int) -> String {
    count == 1 ? loc("oneRecordExport") : label("history_export_details",count.formatted())
}

func legacyPlanNote(_ count:Int) -> String {
    count == 1 ? loc("oneLegacyPlan") : label("plan_legacy_count",count)
}

func completionSubtitle(_ name:String,stages:Int) -> String {
    label(stages == 1 ? "oneStageFinished" : "plan_finished_subtitle",name,stages)
}

func packetCounts(received:Int,parsed:Int) -> String {
    label(received == 1 ? "onePacketReceived" : "packet_counts",received,parsed)
}

// Android's numbered placeholders are substituted from the end. User names and
// titles containing percent signs never become format strings.
func label(_ key: String, _ values: Any...) -> String {
    let labels = Catalog.shared.labels
    var value = labels[Catalog.language]?[key] ?? labels["en"]?[key] ?? loc(key)
    if !values.isEmpty {
        let placeholders = try? NSRegularExpression(pattern: #"%%|%(?:([0-9]+)\$)?,?[ds]"#)
        let matches = placeholders?.matches(in: value, range: NSRange(value.startIndex..., in: value)) ?? []
        for (i, match) in matches.enumerated().reversed() {
            guard let range = Range(match.range, in: value) else { continue }
            if value[range] == "%%" { value.replaceSubrange(range, with: "%"); continue }
            let n = Range(match.range(at: 1), in: value).flatMap { Int(value[$0]) }.map { $0 - 1 } ?? i
            if values.indices.contains(n) { value.replaceSubrange(range, with: String(describing: values[n])) }
        }
    }
    return value
}

// The legacy envelope contains a JSON string for all machines, and the old
// rowing target is an independent option. Neither applies on its own.
struct ArchivedPlanHints {
    struct Ranges:Equatable {
        let frequency:Bounds
        let heart:Bounds
        let sound:Bool
        let vibration:Bool

        func apply(to plan:inout Program) {
            plan.frequency = frequency
            plan.heart = heart
            plan.sound = sound
            plan.vibration = vibration
        }
    }
    let ranges:Ranges?
    let rowingTarget:Int?

    init?(_ raw:String?,machine:String) {
        guard let raw,!raw.isEmpty,(try? PortablePreferences.legacy(raw)) != nil,
              let envelope = try? PortablePreferences.object(raw) else { return nil }
        rowingTarget = machine == "ROWER" ? envelope["target_cadence"] as? Int : nil
        if let hints = try? PortablePreferences.object(envelope["personal_hints"]) {
            func range(_ value:Any?) -> Bounds {
                guard let fields = try? PortablePreferences.object(value) else { return Bounds() }
                return Bounds(mode:fields["enabled"] as? Bool == true ? "CUSTOM" : "OFF",
                              lower:(fields["lower"] as? NSNumber)?.doubleValue,
                              upper:(fields["upper"] as? NSNumber)?.doubleValue)
            }
            let rates = try? PortablePreferences.object(hints["frequency"])
            ranges = Ranges(frequency:range(rates?[machine]),heart:range(hints["heart"]),
                            sound:hints["sound"] as? Bool ?? false,vibration:hints["vibration"] as? Bool ?? false)
        } else { ranges = nil }
        if ranges == nil && rowingTarget == nil { return nil }
    }
}

struct StageOptions {
    let machine:String
    let scale:ResistanceScale?
    let incline:Bool
    let resistance:Bool

    init(machine:String,original:Stage,connectedMachine:String?,family:String,scale:ResistanceScale?) {
        self.machine = machine
        self.scale = machine == connectedMachine ? scale : nil
        incline = machine == "TREADMILL" && (original.incline != nil || (connectedMachine == machine && family == "FTMS"))
        resistance = ["ELLIPTICAL","BIKE"].contains(machine) ||
            (machine == "ROWER" && (original.percent != nil || self.scale != nil))
    }
    var rateKey:String { Self.rateKey(machine) }
    var rateUnit:String { Self.rateUnit(machine) }
    static func rateKey(_ machine:String) -> String {
        machine == "TREADMILL" ? "step_rate" : machine == "ROWER" ? "stroke_rate" : "cadence"
    }
    static func rateUnit(_ machine:String) -> String {
        ["ROWER","TREADMILL"].contains(machine) ? "spm" : "rpm"
    }
}
