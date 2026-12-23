import SwiftUI

struct ActivityTotals {
    var count = 0, demo = 0, time = 0
    private(set) var knownCalories: Double = 0
    private(set) var calorieCount = 0
    var calories:Double? { calorieCount == count ? knownCalories : nil }
    var distance: Double? = 0
    var estimatedCalories = false
    var estimatedDistance = false
    init(_ sessions: [Workout]) {
        for w in sessions where w.end != nil {
            count += 1
            if w.demo { demo += 1 }
            time += w.elapsed
            if let kcal = w.calories { knownCalories += kcal; calorieCount += 1 }
            if let metres = w.distance { distance? += metres } else { distance = nil }
            estimatedCalories = estimatedCalories || w.estimatedCalories == true
            estimatedDistance = estimatedDistance || w.estimatedDistance
        }
    }
    var energy: String { calories.map { number($0,0) } ?? "—" }
    func length(_ imperial: Bool) -> String {
        distance.map { displayNumber($0 / (imperial ? 1609.344 : 1000),digits:1) } ?? "—"
    }
}

struct FreeTrainingCard: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dynamicTypeSize) private var size
    let connect: () -> Void
    let today: () -> Void
    let compact: Bool
    let short: Bool
    let wide: Bool
    @State private var expanded = false
    private let colors = [Color(red:242/255,green:169/255,blue:186/255),Color(red:205/255,green:88/255,blue:73/255),
                          Color(red:241/255,green:216/255,blue:125/255),Color(red:71/255,green:102/255,blue:156/255)]
    private var totals: ActivityTotals {
        ActivityTotals(model.records.filter { $0.owner == model.current?.id && model.current != nil && Calendar.current.isDateInToday($0.start) })
    }
    private var imperial: Bool { model.preferences.imperial }
    private var previous:SavedDevice? {
        guard !model.demo,model.equipment == nil,let id = model.radio.lastEquipmentRequest else { return nil }
        return model.library.saved.first { !$0.heart && $0.peripheral == id }
    }
    private var machine:String { model.recorder?.workout.machine ?? previous?.machine ?? model.machine }
    private var idle:Bool { !model.connected && model.equipment == nil && !model.inUse && previous == nil }
    private var connection:String {
        let fallback = model.recorder?.workout.device ?? previous?.title ?? machineName(machine)
        let name = model.demo ? label("demo") : (model.device.isEmpty ? fallback : model.device)
        let connecting = model.equipment != nil || model.radio.pending(false)
        let status = model.connected ? loc("connected") : connecting ? loc("connecting") : label("disconnected")
        return name + " · " + status
    }
    var body: some View {
        Group {
            if wide {
                HStack(spacing:24) {
                    intro
                    Divider().frame(height:120).overlay(.white.opacity(0.2))
                    summary.frame(maxWidth:.infinity,alignment:.leading)
                }
            } else {
                VStack(alignment:.leading,spacing:short ? 5 : 10) {
                    intro
                    Divider().overlay(.white.opacity(0.2))
                    summary
                }
            }
        }.padding(short ? 12 : 16).frame(maxWidth:.infinity,alignment:.leading).foregroundStyle(.white)
            .background(Color(red:20/255,green:38/255,blue:58/255))
            .clipShape(RoundedRectangle(cornerRadius:23,style:.continuous))
    }

    private var intro: some View {
        VStack(alignment:.leading,spacing:short ? 5 : 10) {
            Text(label("free_training")).font(.title2.bold()).padding(.trailing,wide ? 122 : compact ? 40 : 76)
            if (wide || idle) && !compact && !short && size < .xxLarge {
                Text(label("free_training_help")).font(.subheadline).foregroundStyle(.white.opacity(0.85)).padding(.trailing,wide ? 112 : 76)
            }
            if !idle {
                Button(action:connect) {
                    HStack {
                        if !size.isAccessibilitySize { Image(systemName:machineIcon(machine)) }
                        Text(connection).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        Image(systemName:"chevron.right").font(.caption)
                    }.font(.subheadline.weight(.medium)).padding(.horizontal).frame(minHeight:44)
                        .background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
                }.buttonStyle(.plain).keyboardShortcut("d",modifiers:.command).accessibilityIdentifier("connection")
            }
            if model.pendingStart != nil {
                ProgramStartStatus().tint(.white)
            } else if !model.inUse && model.connected {
                ViewThatFits(in:.horizontal) {
                    HStack { trainingButtons }
                    VStack { trainingButtons }
                }
            } else if !model.inUse {
                Button(action:connect) {
                    ViewThatFits(in:.horizontal) {
                        Label(label(compact || !idle ? "connect" : "connect_equipment"),systemImage:"magnifyingglass").fixedSize()
                        Text(label("connect")).multilineTextAlignment(.center)
                    }.font(.headline).frame(maxWidth:.infinity,minHeight:44)
                }.buttonStyle(HeroButton()).keyboardShortcut(idle ? KeyboardShortcut("d",modifiers:.command) : nil)
                    .accessibilityIdentifier("connect")
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
            .background(alignment:.topTrailing) {
                ZStack {
                    ForEach(0..<4,id:\.self) { i in
                        let diameter = CGFloat(40 + i * 28)
                        Circle().stroke(colors[i],lineWidth:3).frame(width:diameter,height:diameter)
                    }
                }.frame(width:0,height:0).offset(x:wide ? -63 : -24,y:-12).opacity(compact ? 0.42 : 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }

    private var summary:some View {
        VStack(alignment:.leading,spacing:10) {
            if model.store == nil {
                Label(label("summary_unavailable"),systemImage:"exclamationmark.triangle")
            } else if compact && !wide && !expanded {
                Button { expanded = true } label: {
                    HStack { Text(label("compact_today")); Spacer(); Image(systemName:"chevron.down") }
                        .frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("expand-today")
            } else {
                let values = totals
                let columns = [
                    Column("clock.fill","today_time",String(values.time/60000),label("minute_unit")),
                    Column("flame.fill","calories",values.energy,(values.estimatedCalories ? "≈ " : "")+"kcal"),
                    Column("chart.bar.fill","today_count",String(values.count),values.count == 1 ? loc("oneSession") : label("session_unit")),
                    Column("mappin.and.ellipse","distance",values.length(imperial),(values.estimatedDistance ? "≈ " : "")+(imperial ? "mi" : "km"))
                ]
                let heading = label("today_activity")
                let note = demoCountNote(values.demo) ?? ""
                // A button wrapping the whole row also activates when a
                // horizontal drag ends inside its bounds, including on screens
                // that can fit all four columns. Require a tap for navigation.
                VStack(alignment:.leading,spacing:short ? 5 : 10) {
                    HStack {
                        Text(heading).font(.subheadline.bold())
                        Image(systemName:"chevron.right").font(.caption.bold())
                    }
                    ViewThatFits(in:.horizontal) {
                        row(columns,inline:true,font:.title3)
                        row(columns,inline:false,font:.subheadline)
                        ScrollView(.horizontal) { row(columns,inline:false,font:.body) }
                    }
                    if !note.isEmpty { Text(note).font(.caption) }
                }.contentShape(Rectangle())
                    .onTapGesture(perform:today)
                    .accessibilityRepresentation {
                        Button(action:today) {
                            Text(([heading]+columns.map(\.spoken)+[note]).joined(separator:", "))
                        }.accessibilityIdentifier("today")
                    }
                if compact && !wide {
                    Button { expanded = false } label: {
                        HStack { Text(label("show_less")); Spacer(); Image(systemName:"chevron.up") }
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("collapse-today")
                }
            }
        }
    }

    @ViewBuilder private var trainingButtons: some View {
        Button { model.start() } label: {
            Group {
                if size.isAccessibilitySize { Text(label("start_recording")) }
                else { Label(label("start_recording"),systemImage:"play.fill") }
            }.font(.subheadline.bold()).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,minHeight:44)
        }.buttonStyle(HeroButton()).accessibilityIdentifier("start")
        Button { model.enterControl() } label: {
            Text(label("control_only")).font(.subheadline.bold()).frame(maxWidth:.infinity,minHeight:44)
                .overlay(RoundedRectangle(cornerRadius:size.isAccessibilitySize ? 14 : 24).stroke(.white.opacity(0.85)))
        }.buttonStyle(.plain).accessibilityIdentifier("control-only")
    }

    private struct Column {
        let icon:String, name:String, value:String, unit:String
        var spoken:String { name+" "+value+" "+unit }
        init(_ icon:String,_ key:String,_ value:String,_ unit:String) {
            self.icon = icon
            self.name = label(key)
            self.value = value
            self.unit = unit
        }
    }

    // Measure all four cells before choosing an arrangement. Long values
    // scroll together with their units without rounding away more digits.
    private func row(_ columns:[Column],inline:Bool,font:Font) -> some View {
        HStack(spacing:6) {
            ForEach(columns.indices,id:\.self) { i in
                let item = columns[i]
                VStack(spacing:3) {
                    let layout = inline ? AnyLayout(HStackLayout(spacing:3)) : AnyLayout(VStackLayout(spacing:2))
                    layout {
                        Image(systemName:item.icon).foregroundStyle(colors[i])
                        Text(item.name)
                    }.font(.caption2)
                    Text(item.value).font(font.bold().monospacedDigit())
                    Text(item.unit).font(.caption2)
                }.fixedSize(horizontal:true,vertical:false).frame(maxWidth:.infinity)
            }
        }
    }

}

private struct HeroButton: ButtonStyle {
    @Environment(\.dynamicTypeSize) private var size
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.padding(.horizontal,6)
            .padding(.vertical,size.isAccessibilitySize ? 5 : 0)
            .background(Color(red:0,green:0.39,blue:0.80),in:RoundedRectangle(cornerRadius:size.isAccessibilitySize ? 14 : 24))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct ProgramBars: View {
    let program: Program
    var body: some View {
        Canvas { context, size in
            let stages = program.stages
            let total = stages.reduce(0.0) { $0 + $1.target }
            let weighted = program.duration != nil && total > 0
            var x = CGFloat.zero
            for stage in stages {
                let fraction = weighted ? stage.target / total : 1 / Double(stages.count)
                let width = size.width * fraction
                let height = size.height * stage.profileHeight(defaults:program.frequency)
                let recovery = stage.kind == "RECOVERY" || stage.kind == "COOLDOWN"
                let rect = CGRect(x:x,y:size.height-height,width:max(1,width-min(width*0.15,2)),height:height)
                let path = Path(roundedRect:rect,cornerRadius:min(3,width/4))
                context.fill(path,with:.color(Color.accentColor.opacity(recovery ? 0.28 : 0.64)))
                x += width
            }
        }.accessibilityHidden(true)
    }
}

// The software keyboard changes the available height. Keep one instance of
// the search field when the equipment picker moves beside it or above it.
private struct PlanFilterLayout: Layout {
    var compact: Bool

    private func sizes(_ width: CGFloat, _ views: Subviews) -> (CGSize, CGSize, Bool) {
        let ideal = views[0].sizeThatFits(.unspecified)
        let inline = compact && ideal.width + 8 + 188 <= width
        let picker = inline ? ideal : views[0].sizeThatFits(.init(width:width,height:nil))
        let search = views[1].sizeThatFits(.init(width:inline ? width - picker.width - 8 : width,height:nil))
        return (picker,search,inline)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? max(188,subviews[0].sizeThatFits(.unspecified).width)
        let (picker,search,inline) = sizes(width,subviews)
        return CGSize(width:width,height:inline ? max(picker.height,search.height) : picker.height + 8 + search.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (picker,search,inline) = sizes(bounds.width,subviews)
        subviews[0].place(at:CGPoint(x:bounds.minX,y:inline ? bounds.midY - picker.height / 2 : bounds.minY),
                          proposal:ProposedViewSize(picker))
        subviews[1].place(at:CGPoint(x:bounds.minX + (inline ? picker.width + 8 : 0),
                                     y:inline ? bounds.midY - search.height / 2 : bounds.minY + picker.height + 8),
                          proposal:ProposedViewSize(search))
    }
}

struct TrainingHome<Session: View>: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo:.body) private var fullSearchWidth:CGFloat = 250
    let connect: () -> Void
    let today: () -> Void
    @ViewBuilder let session: () -> Session
    @State private var machine = "ELLIPTICAL"
    @State private var initialized = false
    @State private var query = ""
    @State private var duration = 0
    @State private var source = 0
    @State private var detail: Program?
    @State private var draft: ProgramEditSession?
    @State private var legacy = false
    @State private var classified:Program?
    @FocusState private var focused: Bool
    private let sources = ["all_items","plan_my","favorites","builtin_plans"]
    private let lengths = ["all_items","short_plans","medium_plans","long_plans"]
    private var filtered: [Program] {
        let search = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return (Catalog.shared.programs + model.library.personal).filter { p in
            guard p.machine == machine, p.matches(duration:duration),
                  search.isEmpty || p.name.localizedCaseInsensitiveContains(search) else { return false }
            switch source {
            case 1: return !p.builtin
            case 2: return model.preferences.favorites.contains(p.id)
            case 3: return p.builtin
            default: return true
            }
        }
    }
    private var oldPlans: [Program] {
        let plans = model.library.personal
        return plans.filter { p in p.machine == nil && !plans.contains { $0.clonedFrom == p.id && $0.machine != nil } }
    }
    private var supported: Bool { machines.prefix(4).contains(machine) }
    private func create(_ program: Program? = nil, copy: Bool = false) {
        guard let user = model.current else { model.chooseUser(); return }
        let item: Program
        if let program { item = copy || program.builtin ? program.copy(for:user.id) : program }
        else { item = Program(title:label("new_workout"),machine:machine,owner:user.id) }
        draft = ProgramEditSession(item,library:model.library)
    }
    var body: some View {
        // Keep the filters and search in this tab while the live dashboard
        // replaces the library. Closing a report brings back the same choices.
        ZStack {
            if model.inUse { session() }
            else { library.brandToolbar() }
        }
        // Keep the destination registered when a plan starts. Removing its
        // presenter with the library leaves the detail above the running clock.
        .navigationDestination(isPresented:Binding(
            get:{ detail != nil && !model.inUse },
            set:{ if !$0 { detail = nil } }
        )) {
            if let detail {
                ProgramDetail(program:detail,connect:{ self.detail = nil; connect() }, edit:{ copy in
                    self.detail = nil
                    create(detail,copy:copy)
                })
            }
        }
        .onChange(of:model.machine) { if machines.contains($0) { machine = $0 } }
        .onChange(of:model.library.selected) { _ in draft = nil; detail = nil; source = 0; query = ""; duration = 0 }
        .onChange(of:model.inUse) { if $0 { detail = nil; focused = false } }
    }

    private var library: some View {
        GeometryReader { geo in
            let short = geo.size.height < 580 && geo.size.width < 690
            let compact = geo.size.height < 460 || size.isAccessibilitySize || (geo.size.width < 330 && size >= .xxLarge)
            let columns = size >= .xxLarge ? 1 : geo.size.width >= 972 ? 3 : geo.size.width >= 640 ? 2 : 1
            ScrollView {
                LazyVStack(alignment:.leading,spacing:short ? 6 : 14) {
                    FreeTrainingCard(connect:connect,today:today,compact:compact,short:short,
                                     wide:geo.size.width >= 690 && size < .xxLarge)
                    heading
                    filters(short:short,width:geo.size.width - 32)
                    if !supported { Text(label("plan_free_only")).foregroundStyle(.secondary) }
                    else if filtered.isEmpty {
                        VStack(alignment:.leading,spacing:10) {
                            Text(label(source == 2 && query.isEmpty && duration == 0 ? "favorites_empty" : "no_matches"))
                                .foregroundStyle(.secondary)
                            Button {
                                focused = false
                                source = 0
                                duration = 0
                                query = ""
                            } label: {
                                Text(label("reset_filters")).frame(maxWidth:.infinity,minHeight:44)
                            }.buttonStyle(.bordered).accessibilityIdentifier("reset-plans")
                        }
                    } else {
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14,alignment:.top),count:columns),spacing:14) {
                            ForEach(filtered) { p in programCard(p) }
                        }
                    }
                    if !oldPlans.isEmpty {
                        Button(legacyPlanNote(oldPlans.count)) { legacy = true }
                            .disabled(model.identityLocked).accessibilityIdentifier("legacy-plans")
                    }
                }.padding(.horizontal,16).padding(.vertical,10).frame(maxWidth:1180)
            }.scrollDismissesKeyboard(.interactively)
        }.background(Color(uiColor:.systemGroupedBackground))
            .onAppear {
                guard !initialized else { return }
                initialized = true
                if model.connected && machines.contains(model.machine) { machine = model.machine }
            }
            .sheet(item:$draft) { session in
                ProgramEditor(session:session) { source = 1; query = ""; duration = 0; machine = $0.machine ?? machine }
            }
            .sheet(isPresented:$legacy,onDismiss:{
                defer { classified = nil }
                guard let classified,classified.owner == model.current?.id,!model.identityLocked else { return }
                draft = ProgramEditSession(classified,library:model.library)
            }) {
                NavigationStack {
                    List {
                        Text(label("plan_legacy_help"))
                        Text(label("plan_classify_targets"))
                        ForEach(oldPlans) { program in
                            NavigationLink(program.title) {
                                List {
                                    Section {
                                        ForEach(Array(machines.prefix(4)),id:\.self) { equipment in
                                            Button(machineName(equipment)) {
                                                guard let current = model.current, current.id == program.owner else { return }
                                                classified = program.copy(for:current.id,machine:equipment)
                                                legacy = false
                                            }
                                        }
                                    } footer: {
                                        Text(label("plan_classify_targets"))
                                    }
                                }.navigationTitle(program.title).navigationBarTitleDisplayMode(.inline)
                            }
                        }
                    }.navigationTitle(label("plan_assign_machine")).navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button(label("cancel")) { legacy = false } }
                }
            }
    }
    private var heading: some View {
        HStack {
            Text(label(size.isAccessibilitySize ? "compact_plans" : "library")).font(.title3.bold())
            Spacer()
            if supported {
                Button { create() } label: {
                    ViewThatFits(in:.horizontal) {
                        Label(label("new_workout"),systemImage:"plus").font(.subheadline).fixedSize()
                        Image(systemName:"plus").frame(minWidth:28,minHeight:28).accessibilityLabel(label("new_workout"))
                    }
                }.buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule)
                    .disabled(model.identityLocked).accessibilityIdentifier("new-plan")
            }
        }
    }
    private var equipment:some View {
        Menu {
            Picker(label("machine_type"),selection:$machine) {
                ForEach(machines,id:\.self) { key in
                    Label(machineName(key),systemImage:machineIcon(key)).tag(key).accessibilityIdentifier("equipment-"+key)
                }
            }
        } label: {
            HStack(spacing:6) {
                if !size.isAccessibilitySize { Image(systemName:machineIcon(machine)) }
                Text(machineName(machine)).fixedSize(horizontal:false,vertical:true)
                Image(systemName:"chevron.down").font(.caption)
            }.font(.subheadline.weight(.medium)).frame(minHeight:44).contentShape(Rectangle())
        }.accessibilityIdentifier("plan-equipment")
    }
    private func search(compact:Bool) -> some View {
        HStack {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(label("search_plans"),text:$query,
                          prompt:Text(label(compact ? "compact_search" : "search_plans")))
                    .focused($focused).textInputAutocapitalization(.never)
                    .submitLabel(.search).onSubmit { focused = false }.autocorrectionDisabled()
                    .accessibilityLabel(label("search_plans")).accessibilityIdentifier("plan-search")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName:"xmark.circle.fill").frame(minWidth:44,minHeight:44) }
                        .accessibilityLabel(loc("clearSearch")).accessibilityIdentifier("clear-plan-search")
                }
            }.padding(.horizontal,12).frame(minHeight:44)
                .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:12))
            Menu {
                Picker(label("plan_duration_filter"),selection:$duration) {
                    ForEach(lengths.indices,id:\.self) { i in Text(label(lengths[i])).tag(i).accessibilityIdentifier("length-\(i)") }
                }
            } label: {
                Image(systemName:duration == 0 ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .font(.title2).frame(width:44,height:44)
            }.accessibilityLabel(label("plan_duration_filter")).accessibilityIdentifier("plan-duration")
        }
    }
    private func filters(short:Bool,width:CGFloat) -> some View {
        let inline = short && size < .xLarge
        return VStack(alignment:.leading,spacing:short ? 4 : 8) {
            PlanFilterLayout(compact:inline) {
                equipment
                search(compact:inline || width < fullSearchWidth)
            }
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:6) {
                    ForEach(sources.indices,id:\.self) { i in
                        Button { source = i } label: {
                            Text(label(sources[i])).font(.subheadline).padding(.horizontal,11).padding(.vertical,8)
                                .background(source == i ? Color.accentColor.opacity(0.15) : Color(uiColor:.secondarySystemGroupedBackground),in:Capsule())
                                .frame(minHeight:44)
                        }.buttonStyle(.plain).foregroundStyle(source == i ? Color.accentColor : Color.primary)
                            .accessibilityAddTraits(source == i ? .isSelected : []).accessibilityIdentifier("source-\(i)")
                    }
                }
            }
            if duration != 0 {
                Button { duration = 0 } label: { Label(label(lengths[duration]),systemImage:"xmark.circle") }
            }
        }
    }

    private func programCard(_ p:Program) -> some View {
        let starred = model.preferences.favorites.contains(p.id)
        let time = p.duration.map { label("minutes_format",Int($0/60)) + " · " } ?? ""
        return ZStack(alignment:.topTrailing) {
            Button { focused = false; detail = p } label: {
                VStack(alignment:.leading,spacing:6) {
                    Text(p.name).font(.headline).padding(.trailing,44)
                    Text(time + (p.stages.count == 1 ? label("one_stage") : label("stages_format",p.stages.count)))
                        .font(.subheadline).foregroundStyle(.secondary)
                    ProgramBars(program:p).frame(height:40)
                    HStack {
                        Text(p.builtin ? label("builtin_plans") : model.current?.name ?? "").foregroundStyle(.secondary)
                        Text(label(p.stages.contains { $0.percent != nil } ? "plan_control_auto" : "plan_control_manual"))
                            .padding(.horizontal,7).padding(.vertical,4)
                            .background(Color.accentColor.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
                    }.font(.caption)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(16).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("plan-"+p.id)
            Button { model.favorite(p) } label: {
                Image(systemName:starred ? "star.fill" : "star").foregroundStyle(starred ? Color.orange : Color.secondary)
                    .frame(width:48,height:48)
            }.accessibilityLabel(label(starred ? "favorite_remove" : "favorite_add")).accessibilityIdentifier("favorite-"+p.id)
        }.background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
    }
}
