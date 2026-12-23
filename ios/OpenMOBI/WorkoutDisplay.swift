import Foundation

enum DisplayPage: String, CaseIterable, Codable {
    case live = "pipLive", liveMore = "pipLiveMore"

    var scope:String { self == .live ? "compact" : "expanded" }
    var aspect:CGFloat { self == .live ? 2 : 4/3 }
}

struct DisplayOptions: Equatable, Codable {
    var selected:DisplayPage
    private(set) var legacyHeartExclusion = false

    init(selected:DisplayPage = .live) { self.selected = selected }

    // Accept old local stores and version 2 backups, but never cycle pages.
    private enum CodingKeys:String,CodingKey { case selected, rotate, hideHeart }
    init(from decoder:Decoder) throws {
        let values = try decoder.container(keyedBy:CodingKeys.self)
        let raw = try values.decode(String.self,forKey:.selected)
        switch raw {
        case "pipSession","pipStage": selected = .liveMore
        default:
            guard let page = DisplayPage(rawValue:raw) else {
                throw DecodingError.dataCorruptedError(forKey:.selected,in:values,debugDescription:"Unknown display")
            }
            selected = page
        }
        _ = try values.decodeIfPresent(Bool.self,forKey:.rotate)
        legacyHeartExclusion = try values.decodeIfPresent(Bool.self,forKey:.hideHeart) ?? false
    }

    func encode(to encoder:Encoder) throws {
        // Older readers require both Boolean fields in appleDisplays.
        var values = encoder.container(keyedBy:CodingKeys.self)
        try values.encode(selected,forKey:.selected)
        try values.encode(false,forKey:.rotate)
        try values.encode(legacyHeartExclusion,forKey:.hideHeart)
    }
}

// Only localized display fields cross the media boundary. No model, identity,
// radio handle, callback or training command belongs in a frame.
struct WorkoutDisplaySnapshot: Equatable {
    struct Tile: Equatable {
        let label: String
        let number: String
        let unit: String
        let estimated:Bool
        // Resistance is a level followed by an independent percentage.
        // Keep the separator in the rendered frame as well as the caption.
        var suffix:String {
            unit.hasSuffix("%") && unit != "%" ? "· "+unit : unit
        }
        var value:String {
            guard number != "—" else { return number }
            return (estimated ? "≈" : "") + number + (suffix.isEmpty ? "" : " "+suffix)
        }
        init(label:String,value:String,unit:String = "",estimated:Bool = false) {
            self.label = label
            self.number = value
            self.unit = unit
            self.estimated = estimated
        }
    }
    struct Overlay:Equatable {
        let dark:Bool
        let expanded:Bool
        let compactShowsLevel:Bool
        let compactShowsClock:Bool
        let elapsed:Tile?
        let stage:String
        let remaining:String
        let progress:Double?
        let level:Tile?
        let warning:Bool
    }
    let overlay:Overlay
    let session: UUID
    let monotonic: TimeInterval
    let timestamp: String
    let status: String
    let details: String
    let page: String
    let tiles: [Tile]
    let includesHeart: Bool

    var spoken: String {
        let parts = [status,page,details] + tiles.map { $0.label + " " + $0.value } + [timestamp]
        return parts.joined(separator:", ")
    }

    static func make(id: UUID, now: TimeInterval, date: Date, recorder: Recorder?, live: Reading?,
                     machine: String, connected: Bool, demo: Bool, reviewing: Bool, feedback: Feedback?,
                     options: DisplayOptions,
                     settings:PersonalSettings = PersonalSettings(), family:String = "UNKNOWN",
                     scale:ResistanceScale? = nil, automatic:Bool = false, reportsLevel:Bool = true,
                     dark:Bool = false, commanded:Double? = nil,
                     localize t: (String) -> String) -> Self {
        let w = recorder?.workout
        let machine = w?.machine ?? machine
        var reading = connected ? live : nil
        let readable = reportsLevel && feedback?.readable != false
        if !readable { reading?.resistance = nil }
        let page = options.selected
        var flags = [String]()
        if demo { flags.append(t("demoShort")) }
        if !connected { flags.append(t("disconnected")) }
        else if reviewing { flags.append(t("finish")) }
        else if w?.waitingForChoice == true { flags.append(label("plan_finished")) }
        else if let recorder { flags.append(t(recorder.running ? "recording" : "paused")) }
        else { flags.append(t("pipMonitor")) }
        if let feedback,connected {
            flags.append(t("target")+" \(number(feedback.target)) · "+t(feedback.phase(at:now).rawValue))
        } else if connected,scale != nil {
            if !readable { flags.append(t("levelWriteOnly")) }
            else { flags.append(label(automatic && w?.stage != nil ? "overlay_auto" : "overlay_manual")) }
        }
        func tile(_ key:String) -> Tile {
            let name = label(key)
            if key == "duration",let w {
                return Tile(label:name,value:recordDuration(w.elapsed))
            }
            let value = MetricValue.reading(key,machine:machine,family:w?.family ?? family,live:reading,
                                            session:w,totals:recorder?.recent.last?.value,
                                            imperial:settings.imperial,maxLevel:scale?.maximum)
            return Tile(label:name,value:value.text,unit:value.unit,estimated:value.estimated)
        }
        let clock = w.map { Tile(label:label("duration"),value:recordDuration($0.elapsed)) }
        let stageTitle:String
        let remaining:String
        let progress:Double?
        if let w,let plan = w.program,let position = w.position,!w.manualContinuation {
            stageTitle = w.waitingForChoice ? label("completed") : label("stage_format",position.index+1,plan.stages.count)
            if w.waitingForChoice { remaining = label("open_app") }
            else if let percent = w.stageProgressPercent { remaining = "\(percent)%" }
            else { remaining = label("overlay_remaining",w.liveRemaining) }
            progress = w.progress
        } else {
            stageTitle = w == nil ? label("control_only") : label(w?.manualContinuation == true ? "manual" : "free_training")
            remaining = w == nil ? label("not_recording") : (recorder?.running == false ? t("paused") : label("overlay_free_pace"))
            progress = nil
        }
        var level:Tile?
        if connected,scale != nil {
            if readable {
                let actual = tile("resistance")
                level = Tile(label:t("actual"),value:actual.number,unit:actual.unit)
            } else {
                // Only a completed command belongs in the separate setpoint
                // row. A selected actual-resistance tile remains unavailable.
                let sent = feedback?.phase(at:now) == .writeOnly ? feedback?.target : commanded
                level = Tile(label:label("resistance_commanded"),value:sent.map { number($0) } ?? "—")
            }
        }
        let fields = MetricCatalog.selected(settings,machine:machine,scope:page.scope,control:w == nil)
        let overlay = Overlay(dark:dark,expanded:page == .liveMore,
                              compactShowsLevel:fields.contains("resistance") && readable,
                              compactShowsClock:fields.contains("duration"),
                              elapsed:clock,stage:stageTitle,remaining:remaining,progress:progress,
                              level:level,warning:!connected || reviewing || w?.waitingForChoice == true)
        var parts = [String]()
        if let clock,!fields.contains("duration") { parts.append(clock.value) }
        parts += [stageTitle,remaining]
        if let level,!readable || !fields.contains("resistance") { parts.append(level.label+" "+level.value) }
        let time = date.formatted(Date.FormatStyle(date:.omitted,time:.standard).locale(Locale(identifier:Catalog.language)))
        return Self(overlay:overlay,session:id,monotonic:now,timestamp:time,status:flags.joined(separator:" · "),
                    details:parts.joined(separator:" · "),page:t(page.rawValue),tiles:fields.map(tile),
                    includesHeart:fields.contains("heart_rate"))
    }
}
