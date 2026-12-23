import SwiftUI

enum MetricCatalog {
    static let instantExcluded: Set<String> = ["duration","distance","calories","strokes","jump_count","repetitions","jump_interruptions","average_speed"]
    static func choices(_ machine:String) -> [String] {
        let common = ["duration","distance","calories","heart_rate"]
        switch machine {
        case "ELLIPTICAL","BIKE": return common + ["cadence","resistance","power","speed","average_speed"] + (machine == "BIKE" ? [] : ["incline"])
        case "ROWER": return common + ["stroke_rate","strokes","resistance","power","force","pace","speed","average_speed","target_cadence"]
        case "TREADMILL": return common + ["speed","average_speed","incline","step_rate","stride","power","force"]
        case "JUMP_ROPE": return ["duration","calories","heart_rate","jump_count","jump_rate","continuous_jumps","jump_interruptions"]
        case "DUMBBELL": return ["duration","calories","heart_rate","repetitions","load_weight"]
        default: return common
        }
    }
    static func defaults(_ machine:String,free:Bool = false) -> [String] {
        switch machine {
        case "ROWER": return ["distance","calories","stroke_rate","heart_rate","power","pace"]
        case "TREADMILL": return ["distance","calories","speed","heart_rate","step_rate","incline"]
        case "JUMP_ROPE": return ["jump_count","calories","jump_rate","heart_rate","continuous_jumps","jump_interruptions"]
        case "DUMBBELL": return ["repetitions","load_weight","duration","heart_rate"]
        case "ELLIPTICAL","BIKE": return free ? ["cadence","heart_rate","distance","calories","power","speed"] :
            ["distance","calories","cadence","heart_rate","power","speed"]
        default: return ["duration","distance","calories","heart_rate"]
        }
    }
    private static func compactMetric(_ machine:String) -> String {
        switch machine {
        case "TREADMILL": return "speed"
        case "ROWER": return "stroke_rate"
        case "JUMP_ROPE": return "jump_count"
        case "DUMBBELL": return "repetitions"
        case "ELLIPTICAL","BIKE": return "resistance"
        default: return "heart_rate"
        }
    }
    static func limit(_ scope:String) -> Int { scope == "training" ? 12 : scope == "compact" ? 2 : 6 }
    static func selected(_ settings:PersonalSettings,machine:String,scope:String,control:Bool = false,free:Bool = false) -> [String] {
        let allowed = choices(machine)
        let limit = Self.limit(scope)
        let live = ["ROWER":"stroke_rate","TREADMILL":"step_rate","JUMP_ROPE":"jump_rate"][machine] ?? "cadence"
        let fallback:[String]
        if control {
            fallback = ([live,"heart_rate"] + defaults(machine)).filter { !instantExcluded.contains($0) }
        } else if scope == "compact" {
            fallback = ["duration",compactMetric(machine)]
        } else {
            fallback = defaults(machine,free:scope == "training" && free)
        }
        for options in [settings.metrics[scope+"."+machine] ?? settings.metrics[scope] ?? [],fallback] {
            var seen = Set<String>()
            let group = options.filter { allowed.contains($0) && seen.insert($0).inserted }
            if !group.isEmpty { return Array(group.prefix(limit)) }
        }
        return []
    }
}

struct MetricSettings: View {
    @EnvironmentObject private var model: TrainingModel
    let machine: String
    let scope: String
    private var selected: [String] {
        MetricCatalog.selected(model.preferences,machine:machine,scope:scope,control:model.controlOnly,
                               free:model.recorder?.workout.staged == false)
    }
    private var title: String { label(scope == "training" ? "choose_metrics" : scope == "compact" ? "compact_panel" : "expanded_panel") }
    var body: some View {
        NavigationLink {
            MetricList(machine:machine,scope:scope)
        } label: {
            VStack(alignment:.leading) {
                Text(title)
                Text(selected.map { label($0) }.joined(separator:" · ")).font(.footnote).foregroundStyle(.secondary)
            }
        }.accessibilityIdentifier("settings-metrics-"+scope)
    }
}

struct MetricDraft {
    let owner:String?
    let machine:String
    private let original:[String:[String]]
    private let initial:[String:[String]]
    var choices:[String:[String]]
    static let scopes = ["training","compact","expanded"]

    init(library:UserLibrary,machine:String,control:Bool,free:Bool) {
        self.machine = machine
        owner = library.current?.id
        original = library.preferences.metrics
        initial = Dictionary(uniqueKeysWithValues:Self.scopes.map { scope in
            (scope,MetricCatalog.selected(library.preferences,machine:machine,scope:scope,
                                          control:control,free:free))
        })
        choices = initial
    }

    func apply(to library:inout UserLibrary) throws {
        guard owner == library.current?.id else { throw UserLibrary.Problem.stale }
        var updated = library.preferences
        for scope in Self.scopes where choices[scope] != initial[scope] {
            let key = scope+"."+machine
            guard original[key] == updated.metrics[key],original[scope] == updated.metrics[scope] else {
                throw UserLibrary.Problem.stale
            }
            guard let fields = choices[scope],!fields.isEmpty,fields.count <= MetricCatalog.limit(scope),
                  Set(fields).count == fields.count,Set(fields).isSubset(of:MetricCatalog.choices(machine)) else {
                throw UserLibrary.Problem.invalid
            }
            updated.metrics[key] = fields
        }
        library.preferences = updated
    }
}

struct MetricList: View {
    struct Suspended {
        let scope:String
        let draft:MetricDraft
    }

    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let machine:String
    @State private var scope:String
    @State private var draft:MetricDraft?
    private let window:UUID?
    @Binding private var suspended:Suspended?

    init(machine:String,scope:String,window:UUID? = nil,suspended:Binding<Suspended?> = .constant(nil)) {
        self.machine = machine
        self.window = window
        _suspended = suspended
        _scope = State(initialValue:scope)
    }
    private func restoreWorkout(_ target:UUID?) {
        guard let target,target == window,let draft else { return }
        suspended = Suspended(scope:scope,draft:draft)
        dismiss()
    }
    private var selected:[String] { draft?.choices[scope] ?? [] }
    private var limit:Int { MetricCatalog.limit(scope) }
    private func move(_ item:String,by delta:Int) {
        var list = selected
        guard let i = list.firstIndex(of:item),list.indices.contains(i+delta) else { return }
        list.swapAt(i,i+delta)
        draft?.choices[scope] = list
    }
    private func reorder(_ item:String,_ earlier:Bool) -> some View {
        Button { move(item,by:earlier ? -1 : 1) } label: {
            Image(systemName:earlier ? "chevron.up" : "chevron.down").frame(width:44,height:44)
        }.buttonStyle(.borderless)
            .disabled(item == (earlier ? selected.first : selected.last))
            .accessibilityLabel(label(earlier ? "move_up" : "move_down")+" "+label(item))
            .accessibilityIdentifier((earlier ? "earlier-" : "later-")+item)
    }
    private func field(_ item:String) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
        return layout {
            Text(label(item)).frame(maxWidth:.infinity,alignment:.leading)
            HStack(spacing:0) {
                reorder(item,true)
                reorder(item,false)
                Button(role:.destructive) { draft?.choices[scope] = selected.filter { $0 != item } } label: {
                    Image(systemName:"minus.circle").frame(width:44,height:44)
                }.buttonStyle(.borderless).disabled(selected.count <= 1)
                    .accessibilityLabel(label("delete")+" "+label(item)).accessibilityIdentifier("remove-metric-"+item)
            }
        }
    }

    var body:some View {
        List {
            Section {
                Label(machineName(machine),systemImage:machineIcon(machine)).font(.headline)
                Picker(label("display_settings"),selection:$scope) {
                    ForEach(MetricDraft.scopes,id:\.self) { key in
                        Text(label(key == "training" ? "training_screen" : key+"_panel")).tag(key)
                    }
                }.pickerStyle(.menu).accessibilityIdentifier("metric-scope")
            }
            Section {
                ForEach(selected,id:\.self) { field($0) }
                    .onMove { offsets,destination in
                        var value = selected
                        value.move(fromOffsets:offsets,toOffset:destination)
                        draft?.choices[scope] = value
                    }
            } header: {
                Text(label("metric_selection_help",limit)).textCase(nil)
                    .fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("metric-instructions")
            } footer: {
                Text("metricPickerHint")
                if scope == "expanded" { Text("pipExpandedHint") }
            }
            Section {
                ForEach(MetricCatalog.choices(machine).filter { !selected.contains($0) },id:\.self) { key in
                    Button { draft?.choices[scope] = selected + [key] } label: {
                        Label(label(key),systemImage:"plus.circle").frame(minHeight:44)
                    }.disabled(selected.count >= limit).accessibilityIdentifier("add-metric-"+key)
                }
            }
        }.id(scope).environment(\.editMode,.constant(.active))
            .navigationTitle(label("choose_metrics")).navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(label("cancel")) { dismiss() }.accessibilityIdentifier("cancel-metrics")
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button(label("save")) {
                        guard let draft else { return }
                        if model.updateLibrary({ try draft.apply(to:&$0) }) { dismiss() }
                    }.disabled(draft == nil || model.busy).accessibilityIdentifier("save-metrics")
                }
            }.onAppear {
                guard draft == nil else { return }
                if let previous = suspended,previous.draft.machine == machine,previous.draft.owner == model.current?.id {
                    scope = previous.scope
                    draft = previous.draft
                } else {
                    draft = MetricDraft(library:model.library,machine:machine,control:model.controlOnly,
                                        free:model.recorder?.workout.staged == false)
                }
                if window != nil { suspended = nil }
                restoreWorkout(model.restoreWindow)
            }.onChange(of:model.restoreWindow,perform:restoreWorkout)
    }
}

struct MetricValue: Equatable {
    let text: String
    let unit: String
    let estimated: Bool
    private let spokenUnit:String
    init(_ text:String,_ unit:String = "",_ estimated:Bool = false,spokenUnit:String? = nil) {
        self.text = text
        self.unit = unit
        self.spokenUnit = spokenUnit ?? unit
        self.estimated = text != "—" && estimated
    }
    // Live tiles keep a stable unit when a sensor has no current reading.
    // In summaries and spoken PiP captions the placeholder stays a single dash.
    var visible:String { (estimated ? "≈" : "") + text + (text == "—" || unit.isEmpty ? "" : " "+unit) }
    var spoken:String {
        guard text != "—" else { return loc("noReading") }
        let key = "unit."+spokenUnit
        let full = spokenUnit.isEmpty || spokenUnit.hasSuffix("%") && spokenUnit != "%" ? unit :
            Catalog.bundle.localizedString(forKey:key,value:unit,table:nil)
        return (estimated ? loc("estimateFlag")+" " : "") + text + (full.isEmpty ? "" : " "+full)
    }
    static func reading(_ key:String,machine:String,family:String,live m:Reading?,session w:Workout?,
                        totals:Reading?,imperial:Bool,maxLevel:Double? = nil) -> Self {
        func decimal(_ value:Double?,_ unit:String,_ places:Int=1,_ estimated:Bool=false) -> Self {
            guard let value, value.isFinite else { return Self("—",unit) }
            let name = unit == "spm" && machine == "TREADMILL" ? "steps" : unit
            return Self(displayNumber(value,digits:places),unit,estimated,spokenUnit:name)
        }
        func count(_ n:Int?,_ unit:String = "") -> Self { Self(n.map(String.init) ?? "—",unit) }
        let speedUnit = imperial ? "mph" : "km/h", factor = imperial ? 2.236936 : 3.6
        var speed = m?.speed
        if speed == nil, ["V1","V2","HUANTONG"].contains(family), let rpm = m?.cadence,
           (0...300).contains(rpm), ["ELLIPTICAL","BIKE"].contains(machine) {
            speed = rpm/2.68/(machine == "ELLIPTICAL" ? 4 : 1)/3.6
        }
        switch key {
        case "duration": return Self(w.map { elapsed($0.elapsed) } ?? label("not_recording"))
        case "distance": return decimal(w?.distance.map { $0/(imperial ? 1609.344 : 1000) },imperial ? "mi" : "km",2,w?.estimatedDistance == true)
        case "calories": return decimal(w?.calories,"kcal",1,w?.estimatedCalories == true)
        case "heart_rate": return count(m?.heart.flatMap { $0 > 0 ? $0 : nil },"bpm")
        case "speed": return decimal(speed.map { $0*factor },speedUnit,1,m?.speed == nil)
        case "resistance":
            let percent = maxLevel.flatMap { limit in limit > 0 ? m?.resistance.flatMap { Int(exactly:($0/limit*100).rounded()).map { String($0)+"%" } } : nil }
            return decimal(m?.resistance,percent ?? "",m?.resistance?.rounded() == m?.resistance ? 0 : 1)
        case "cadence":
            if machine == "ROWER" { return decimal(m?.cadence,"spm") }
            if machine == "TREADMILL" || (m?.cadence == nil && m?.stepRate != nil) { return decimal(m?.stepRate ?? m?.cadence,"spm") }
            return decimal(m?.cadence,"rpm")
        case "stroke_rate": return decimal(m?.cadence,"spm")
        case "strokes": return count(w?.strokes)
        case "force": return decimal(m?.force,"N",0)
        case "incline": return decimal(m?.incline,"%")
        case "step_rate": return decimal(m?.stepRate,"spm")
        case "stride": return decimal(m?.stride.map { $0*100 },"cm",0,family == "V2")
        case "target_cadence":
            if let plan = w?.program, let stage = w?.currentStage, w?.position?.finished == nil {
                let range = stage.frequency.resolved(plan.frequency)
                if range.enabled { return Self([range.lower,range.upper].compactMap { $0 }.map { number($0) }.joined(separator:"–"),"spm") }
            }
            return Self("—","spm")
        case "power": return decimal(m?.watts,"W",0,m?.estimated == true)
        case "jump_count": return count(totals?.jumps)
        case "jump_rate": return decimal(m?.cadence,"/min",0)
        case "continuous_jumps": return count(m?.continuousJumps)
        case "jump_interruptions": return count(totals?.interruptions)
        case "repetitions": return count(totals?.repetitions)
        case "load_weight": return decimal(m?.load.map { $0*(imperial ? 2.2046226 : 1) },imperial ? "lb" : "kg")
        case "pace":
            guard let speed, speed > 0, speed.isFinite,
                  let seconds = Int(exactly:ceil(floor(500/speed*1000)/1000)) else { return Self("—","/500 m") }
            return Self(label("minutes_seconds",seconds/60,seconds%60),"/500 m")
        case "average_speed":
            guard let w, w.elapsed > 0 else { return Self("—",speedUnit) }
            return decimal(w.distance.map { $0*1000/Double(w.elapsed)*factor },speedUnit,1,w.estimatedDistance)
        default: return Self("—")
        }
    }
}

// Use the available panel width (including split windows), never the device
// model. Keep the same leading reading in view when a resize changes capacity.
struct MetricGrid {
    let columns: Int
    let capacity: Int

    init(width: CGFloat, scale: CGFloat, count: Int, spacious: Bool, accessibility: Bool) {
        let usable = width / max(1, scale)
        if accessibility || usable < 260 || count <= 1 {
            columns = 1
        } else if usable >= (spacious ? 350 : 420), count >= 3, count != 4 {
            columns = 3
        } else {
            columns = 2
        }
        capacity = spacious && columns == 2 ? 6 : columns * 2
    }
}

struct MetricPages: View {
    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo:.body) private var scale: CGFloat = 1
    // An index in the selected list, not a page number tied to one orientation.
    @Binding var firstMetric:Int
    let width:CGFloat
    let expanded:Bool
    let dense:Bool
    let edit:() -> Void
    private var workout: Workout? { model.recorder?.workout }
    private var machine: String { workout?.machine ?? model.machine }
    private var largeFree:Bool { expanded && width >= 550 && workout?.program == nil }
    private var rowHeight:CGFloat {
        if largeFree { return 112 }
        if expanded { return dense ? 86 : 102 }
        if dense { return width >= 360 ? 74 : 64 }
        return workout?.program == nil ? 88 : 96
    }
    private var keys:[String] {
        MetricCatalog.selected(model.preferences,machine:machine,scope:"training",control:workout == nil,free:workout?.staged == false)
    }
    var body: some View {
        let fields = keys
        let grid = MetricGrid(width:width,scale:scale,count:fields.count,spacious:expanded,accessibility:size.isAccessibilitySize)
        let pages = max(1,(fields.count + grid.capacity - 1)/grid.capacity)
        let index = min(firstMetric/grid.capacity,pages-1)
        let visible = Array(fields.dropFirst(index*grid.capacity).prefix(grid.capacity))
        let staged = workout?.program != nil
        VStack(alignment:.leading,spacing:0) {
            if staged {
                ViewThatFits(in:.horizontal) {
                    HStack { title; Spacer(minLength:2); navigation(index,pages,grid.capacity) }
                    VStack(alignment:.leading,spacing:0) { title; navigation(index,pages,grid.capacity) }
                }.padding(.horizontal,8)
            }
            VStack(spacing:0) {
                ForEach(0..<((min(grid.capacity,fields.count)+grid.columns-1)/grid.columns),id:\.self) { row in
                    Divider()
                    HStack(spacing:0) {
                        ForEach(0..<grid.columns,id:\.self) { column in
                            let offset = row*grid.columns+column
                            Group {
                                if visible.indices.contains(offset) {
                                    tile(visible[offset],firstRow:row == 0)
                                } else { Color.clear.accessibilityHidden(true) }
                            }
                            .padding(.horizontal,width < 360 ? 9 : 12)
                            .padding(.vertical,dense ? 5 : 8)
                            .frame(maxWidth:.infinity,minHeight:rowHeight,alignment:.leading)
                            .overlay(alignment:.leading) { if column != 0 { Rectangle().fill(Color(uiColor:.separator)).frame(width:0.5) } }
                        }
                    }.fixedSize(horizontal:false,vertical:true)
                }
            }.contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance:24).onEnded { drag in
                    let x = drag.translation.width
                    guard abs(x) > max(44,abs(drag.translation.height)*2) else { return }
                    firstMetric = min(pages-1,max(0,index+(x < 0 ? 1 : -1))) * grid.capacity
                })
            if !staged { navigation(index,pages,grid.capacity) }
            else {
                HStack(spacing:5) {
                    ForEach(0..<pages,id:\.self) { i in
                        Circle().fill(i == index ? Color.accentColor : Color.secondary.opacity(0.28)).frame(width:5,height:5)
                    }
                }.frame(maxWidth:.infinity).frame(height:dense ? 18 : 24).accessibilityHidden(true)
            }
        }.onChange(of:fields) { _ in firstMetric = 0 }
            .onChange(of:machine) { _ in firstMetric = 0 }
    }

    private var title:some View {
        Button(action:edit) {
            Text(label("workout_metrics")).font(.subheadline.weight(.semibold))
                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label("choose_metrics")).accessibilityIdentifier("metrics-title")
    }

    private func navigation(_ index:Int,_ pages:Int,_ capacity:Int) -> some View {
        HStack(spacing:0) {
            Button { firstMetric = (index-1)*capacity } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }
                .disabled(index == 0).opacity(index == 0 ? 0.32 : 1).accessibilityLabel(label("previous_metrics")).accessibilityIdentifier("previous-metrics")
            if workout?.program == nil { Spacer() }
            Text("\(index+1)/\(pages)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityIdentifier("metric-page")
            if workout?.program == nil { Spacer() }
            Button { firstMetric = (index+1)*capacity } label: { Image(systemName:"chevron.right").frame(width:44,height:44) }
                .disabled(index+1 == pages).opacity(index+1 == pages ? 0.32 : 1).accessibilityLabel(label("next_metrics")).accessibilityIdentifier("next-metrics")
        }
    }

    private func tile(_ key:String,firstRow:Bool) -> some View {
        let value = MetricValue.reading(key,machine:machine,family:workout?.family ?? model.family,live:model.live,
                session:workout,totals:model.recorder?.recent.last?.value,imperial:model.preferences.imperial,
                maxLevel:model.scale?.maximum)
        let mark = value.estimated && workout?.program != nil
        let pointSize:CGFloat
        if workout == nil && firstRow { pointSize = expanded ? 56 : 42 }
        else if largeFree { pointSize = 48 }
        else if expanded { pointSize = workout?.program == nil ? 40 : 36 }
        else { pointSize = width < 360 ? 29 : workout?.program == nil ? 34 : 32 }
        let number = Text((value.estimated && !mark ? "≈" : "") + value.text)
            .font(value.text == label("not_recording") ? .headline :
                    .system(size:pointSize*scale,weight:.semibold))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
        return VStack(alignment:.leading,spacing:2) {
            Text(label(key)+(mark ? " ≈" : "")).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
            if value.unit.isEmpty { number }
            else {
                let unit = Text(value.unit).font(.subheadline).foregroundStyle(.secondary)
                ViewThatFits(in:.horizontal) {
                    HStack(alignment:.firstTextBaseline,spacing:3) { number; unit.fixedSize() }
                    VStack(alignment:.leading,spacing:0) { number; unit }
                }
            }
        }.accessibilityElement(children:.ignore).accessibilityLabel(Text(label(key)))
            .accessibilityValue(Text(value.spoken)).accessibilityIdentifier("metric-"+key)
    }
}
