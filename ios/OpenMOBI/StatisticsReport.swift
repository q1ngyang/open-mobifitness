import Foundation

// A report is a frozen human-readable view. Exchange CSV deliberately keeps
// the original units and machine keys instead.
struct StatisticsReport {
    let records:[Workout]
    let library:UserLibrary
    let language:String
    let imperial:Bool
    private var locale:Locale { Locale(identifier:language) }

    init(_ records:[Workout],library:UserLibrary) {
        self.records = records
        self.library = library
        self.language = library.language.isEmpty ? Catalog.language : library.language
        self.imperial = library.preferences.imperial
    }
    private func s(_ key:String) -> String {
        let catalog = Catalog.shared.labels
        return catalog[language]?[key] ?? catalog["en"]?[key] ?? key
    }
    private func safe(_ text:String) -> String {
        if let first = text.trimmingCharacters(in:.whitespacesAndNewlines).first, "=+-@".contains(first) { return "'"+text }
        return text
    }
    private func number(_ x:Double?,_ places:Int = 1) -> String {
        guard let x,x.isFinite else { return "—" }
        return displayNumber(x,digits:places,locale:locale)
    }
    private func clock(_ ms:Int) -> String {
        ms >= 3600000 ? elapsed(ms) : String(format:"%02d:%02d",ms/60000,ms/1000%60)
    }
    private func source(_ code:String?) -> String {
        s(["user":"report_user_entered","default":"report_default","legacy":"report_legacy"][code ?? ""] ?? "plan_unrecorded")
    }
    private struct Column {
        let key:String
        let name:String
        let unit:String
        var value:String
        var estimated:Bool
        var header:String { unit.isEmpty ? name : name+" ("+unit+")" }
    }

    private func columns(_ w:Workout,_ summary:SessionSummary) -> [Column] {
        let machine = w.machine
        var row = [Column]()
        func add(_ key:String,_ value:String,_ unit:String = "",estimated:Bool = false) {
            let title = key == "average_speed" ? "report_overall_speed" : key
            row.append(Column(key:key,name:s(title),unit:unit,value:value,estimated:estimated && value != "—"))
        }
        add("duration",clock(w.elapsed))
        add("calories",number(w.calories,0),"kcal",estimated:w.estimatedCalories == true)
        if w.distanceApplicable {
            let km = w.distance.map { $0 / (imperial ? 1609.344 : 1000) }
            add("distance",number(km,2),imperial ? "mi" : "km",estimated:w.estimatedDistance)
            let speed = w.elapsed > 0 ? km.map { $0*3600000/Double(w.elapsed) } : nil
            add("average_speed",number(speed),imperial ? "mph" : "km/h",estimated:w.estimatedDistance)
        }
        for key in w.reportCounts { add(key,summary.counts[key].map(String.init) ?? "—") }
        for metric in w.reportSeries {
            guard let series = summary.metrics[metric] else { continue }
            let key:String
            if metric == .cadence && machine == "ROWER" { key = "stroke_rate" }
            else if metric == .cadence && machine == "JUMP_ROPE" { key = "jump_rate" }
            else { key = metric.rawValue }
            let estimated = metric == .power ? summary.estimatedPower : [.speed,.pace].contains(metric) && summary.estimatedSpeed
            let unit = metric == .pace ? "/500m" : metric.unit(machine,imperial:imperial)
            let places = metric.decimalPlaces
            for (kind,value) in [("metric_average",series.average),("metric_maximum",series.high),("report_minimum",series.low)] {
                var name = s(kind).replacingOccurrences(of:"%1$s",with:s(key)).replacingOccurrences(of:"%s",with:s(key))
                if metric == .pace,kind != "metric_average" { name = s(kind == "report_minimum" ? "report_pace_fastest" : "report_pace_slowest") }
                var string = number(value.map { metric.convert($0,imperial:imperial) },places)
                if metric == .pace,let value {
                    string = Int(exactly:(value*1000).rounded(.down)).map(clock) ?? "—"
                }
                row.append(Column(key:key+"."+kind,name:name,unit:unit,value:string,estimated:estimated && value != nil))
            }
        }
        return row
    }

    func write(_ url:URL,history:History,progress:(Int)->Void = { _ in }) throws {
        var seen = Set<String>()
        let fields = machines.flatMap { machine in
            columns(Workout(device:"",machine:machine,family:"UNKNOWN",staged:false),SessionSummary())
        }.filter { seen.insert($0.key).inserted }
        let header = ["local_date","end_date","machine_type","title","devices","report_owner","report_started_user"].map(s) +
            fields.map(\.header) + ["estimated_values","source_data","status_label","energy_source","sample_count",
                                     "user_weight_optional","user_met","report_default"].map(s)
        try Data(("\u{feff}"+Exchange.row(header,quoteAll:false)).utf8).write(to:url,options:.withoutOverwriting)
        let file = try FileHandle(forWritingTo:url)
        defer { try? file.close() }
        try file.seekToEnd()
        let date = DateFormatter()
        date.locale = Locale(identifier:"en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
        let names = Dictionary(uniqueKeysWithValues:library.profiles.map { ($0.id,$0.name) })
        for (index,w) in records.enumerated() {
            try Task.checkCancellation()
            let stats = try history.summary(w)
            let values = columns(w,stats)
            let byID = Dictionary(uniqueKeysWithValues:values.map { ($0.key,$0.value) })
            let flags = values.filter(\.estimated).map(\.name).joined(separator:"; ")
            date.timeZone = TimeZone(identifier:w.zone) ?? TimeZone(secondsFromGMT:0)
            let owner = w.owner.map { (names[$0] ?? "")+" · "+$0 } ?? s("history_unassigned")
            let machine = w.machine == "HEART" ? "heart_rate" : "machine_"+w.machine.lowercased()
            let plan = w.recordedTitle ?? s("plan_unrecorded")
            let end = w.originalEnd == "" ? "" : w.end.map(date.string) ?? ""
            var cells = [date.string(from:w.start),end,s(machine),plan,w.device,owner,w.startedName ?? ""]
            cells += fields.map { byID[$0.key] ?? "" }
            cells += [flags,s(w.demo ? "demo" : "real_data"),s(w.reportStatus),s(w.energySourceKey),
                      String(stats.samples),number(w.weight),number(w.met),
                      "weight: "+source(w.weightSource)+"; MET: "+source(w.metSource)]
            try file.write(contentsOf:Data(Exchange.row(cells.map(safe),quoteAll:false).utf8))
            progress(index+1)
        }
        try file.synchronize()
    }
}

extension Workout {
    var recordedTitle:String? {
        workoutName.flatMap { $0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil : $0 }
    }
    var reportStatus:String { status ?? (end == nil ? "active" : "completed") }
    var energySourceKey:String {
        switch energyModel {
        case "legacy-v1": return "energy_legacy"
        case "met": return "energy_met"
        case "device": return "measured_label"
        case "mixed": return "energy_mixed"
        default:
            if estimatedCalories == true { return met == nil ? "energy_unknown" : "energy_met" }
            return calories == nil ? "energy_unknown" : "measured_label"
        }
    }
    var reportSeries:[SeriesMetric] {
        let units = captured?.units ?? [:]
        switch machine {
        case "ELLIPTICAL","BIKE":
            var result:[SeriesMetric] = [.heart,.cadence,.speed,.power,.resistance]
            if units["incline"] == "percent" { result.append(.incline) }
            if units["force"] == "N" { result.append(.force) }
            return result
        case "ROWER": return [.heart,.cadence,.speed,.pace,.power,.resistance,.force]
        case "TREADMILL": return [.heart,.steps,.speed,.incline,.stride,.power,.force]
        case "JUMP_ROPE": return [.heart,.cadence]
        case "DUMBBELL": return [.heart,.load]
        case "UNKNOWN":
            return [.heart]+[(SeriesMetric.speed,"speed","m/s"),(.power,"power","W"),(.resistance,"resistance","level"),
                    (.incline,"incline","percent"),(.force,"force","N"),(.load,"load","kg")].compactMap {
                units[$0.1] == $0.2 ? $0.0 : nil
            }
        default: return [.heart]
        }
    }
}
