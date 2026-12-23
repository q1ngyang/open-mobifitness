import SwiftUI

struct ProgramStartStatus: View {
    @EnvironmentObject private var model: TrainingModel
    var body: some View {
        HStack(spacing:12) {
            ProgressView().accessibilityHidden(true)
            Text(label("awaiting_data")).font(.subheadline).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
            Button(action:model.cancelPendingStart) {
                Text(label("cancel")).frame(minWidth:44,minHeight:44)
            }.buttonStyle(.bordered).accessibilityIdentifier("cancel-plan-start")
        }
    }
}

struct ProgramDetail: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var vertical
    private var compactActions:Bool { type.isAccessibilitySize || vertical == .compact }
    private var connectionNote:some View {
        Text(label(model.connected ? "plan_device_mismatch" : "plan_device_disconnected")).font(.footnote)
    }
    let program: Program
    let connect: () -> Void
    let edit: (Bool) -> Void
    @State private var deleting = false
    private var matches: Bool { model.connected && model.machine == program.machine }
    private var hint: String {
        switch program.machine {
        case "TREADMILL": return "plan_treadmill_help"
        case "ROWER": return "plan_rower_help"
        default: return "plan_resistance_help"
        }
    }
    var body: some View {
        List {
            Section {
                Text(machineName(program.machine ?? "") + " · " + (program.builtin ? label("builtin_plans") : model.current?.name ?? ""))
                    .foregroundStyle(Color.accentColor)
                if compactActions && !matches { connectionNote }
                ProgramBars(program:program).frame(height:75)
                Text(label(hint)).font(.subheadline).foregroundStyle(.secondary)
                if program.builtin && program.id.hasPrefix("interval10_") { Text(label("plan_short_interval_help")).font(.footnote) }
            }
            Section(label("plan_defaults")) {
                bounds(program.frequency, program.heart)
                Label(label("hint_sound"),systemImage:program.sound ? "speaker.wave.2" : "speaker.slash")
                Label(label("hint_vibration"),systemImage:program.vibration ? "iphone.radiowaves.left.and.right" : "iphone.slash")
            }
            Section(label("stage_overview")) {
                ForEach(Array(program.stages.enumerated()),id:\.element.id) { index, stage in
                    VStack(alignment:.leading,spacing:8) {
                        Text("\(index + 1). " + Stage.name(stage.kind)).font(.headline)
                        Text(stage.description)
                        if let percent = stage.percent {
                            Text(label("stage_target",percent))
                            if matches, let level = model.level(for:percent) {
                                Text(label("stage_level",number(level),model.scale?.percent(level) ?? percent))
                            }
                        }
                        if let speed = stage.speed {
                            let miles = model.preferences.imperial
                            Text(label("stage_speed_target") + " · " + number(speed * (miles ? 2.236936292 : 3.6)) + (miles ? " mph" : " km/h"))
                        }
                        if let incline = stage.incline { Text(label("stage_incline_target") + " · " + number(incline)) }
                        bounds(stage.frequency.resolved(program.frequency),stage.heart.resolved(program.heart))
                    }.padding(.vertical,6)
                }
            }
            if !program.builtin {
                Section {
                    Button(label("duplicate")) { edit(true) }
                    Button(label("delete"),role:.destructive) { deleting = true }.accessibilityIdentifier("delete-plan")
                }.disabled(model.identityLocked)
            }
        }.navigationTitle(program.name).navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge:.bottom) {
                VStack(alignment:.leading) {
                    if model.pendingStart != nil {
                        ProgramStartStatus()
                    } else if compactActions {
                        HStack { actions }.controlSize(.small)
                    } else {
                        if !matches { connectionNote }
                        ViewThatFits(in:.horizontal) {
                            HStack { actions }
                            VStack { actions }
                        }
                    }
                }.frame(maxWidth:720).padding(compactActions ? 8 : 16).background(.regularMaterial)
            }
            .alert(program.name,isPresented:$deleting) {
                Button(label("cancel"),role:.cancel) {}
                Button(label("delete"),role:.destructive) {
                    guard !model.identityLocked else { return }
                    if model.updateLibrary({ lib in
                        guard let index = lib.personal.firstIndex(of:program), lib.personal[index].owner == lib.selected else { throw UserLibrary.Problem.stale }
                        lib.plans.removeAll { $0.id == program.id }
                        lib.preferences.favorites.remove(program.id)
                    }) { dismiss() }
                }.accessibilityIdentifier("confirm-delete-plan")
            }
    }
    @ViewBuilder private var actions: some View {
        Button { edit(false) } label: {
            let title = label(program.builtin ? "duplicate" : "edit")
            if compactActions {
                TrainingActionTitle(title:title,symbol:program.builtin ? "doc.on.doc" : "pencil")
            } else { Text(title).frame(maxWidth:.infinity,minHeight:44) }
        }.buttonStyle(.bordered).disabled(model.identityLocked)
        Button {
            if matches { model.start(program) } else { connect() }
        } label: {
            let title = label(matches ? "start" : "connect_equipment")
            if compactActions {
                TrainingActionTitle(title:title,symbol:matches ? "play.fill" : "magnifyingglass",
                                    brief:loc(matches ? "start" : "connect"))
            } else { Text(title).frame(maxWidth:.infinity,minHeight:44) }
        }.buttonStyle(.borderedProminent).disabled(model.identityLocked).accessibilityIdentifier("start-plan")
    }

    @ViewBuilder private func bounds(_ frequency:Bounds,_ heart:Bounds) -> some View {
        let type = program.machine ?? ""
        Text(label(StageOptions.rateKey(type)) + " · " + frequency.text(StageOptions.rateUnit(type)))
            .foregroundStyle(.secondary).font(.subheadline)
        Text(label("heart_rate") + " · " + heart.text("bpm")).foregroundStyle(.secondary).font(.subheadline)
    }
}

// The same window can move between displays. SwiftUI recreates the
// presented views during that handoff, even while the sheets are open.
// Keep the edits and the original revision on the presenting window.
final class ProgramEditSession: ObservableObject, Identifiable {
    let original: Program
    let existing: Bool
    @Published var draft: Program
    @Published var editing: StageEditSession?

    init(_ program:Program,library:UserLibrary) {
        original = program
        existing = library.plans.contains { $0.id == program.id }
        draft = program
    }

    func apply(_ value:Stage) {
        if let index = draft.stages.firstIndex(where: { $0.id == value.id }) { draft.stages[index] = value }
        else if draft.stages.count < 200 { draft.stages.append(value) }
    }
}

final class StageEditSession: ObservableObject, Identifiable {
    let original: Stage
    @Published var draft: Stage
    @Published var speedOn: Bool
    @Published var inclineOn: Bool
    @Published var resistanceOn: Bool
    @Published var hintsEdited = false

    init(_ stage:Stage) {
        original = stage
        draft = stage
        speedOn = stage.speed != nil
        inclineOn = stage.incline != nil
        resistanceOn = stage.percent != nil
    }

    var changed:Bool {
        draft != original || speedOn != (original.speed != nil) ||
            inclineOn != (original.incline != nil) || resistanceOn != (original.percent != nil)
    }
}

struct ProgramEditor: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: ProgramEditSession
    let saved: (Program) -> Void
    @State private var discard = false
    @State private var error: String?
    @State private var preview:ArchivedPlanHints.Ranges?
    @State private var hintRevision = 0
    @FocusState private var field:String?
    private var machine:String { session.draft.machine ?? "" }
    private var validRanges: Bool { session.draft.frequency.valid() && session.draft.heart.valid(heart:true) }
    private var archived:ArchivedPlanHints? {
        guard let user = model.current,user.id == session.draft.owner else { return nil }
        return ArchivedPlanHints(user.legacyHints,machine:machine)
    }
    var body: some View {
        NavigationStack {
            EditorForm(prefix:"plan",frequency:session.draft.frequency,heart:session.draft.heart,save:save) {
                Section(machineName(machine) + " · " + (model.current?.name ?? "")) {
                    TextField(label("title"),text:$session.draft.title).accessibilityIdentifier("plan-title")
                        .focused($field,equals:"title").submitLabel(.done).onSubmit { field = nil }
                    ProgramBars(program:session.draft).frame(height:48)
                }
                Section(label("plan_defaults")) {
                    Group {
                        RangeFields(title:label(StageOptions.rateKey(machine)),bounds:$session.draft.frequency,unit:StageOptions.rateUnit(machine),focus:$field,
                                    errorInFooter:error == "invalid_hint_bounds")
                        RangeFields(title:label("heart_rate"),bounds:$session.draft.heart,unit:"bpm",focus:$field,
                                    errorInFooter:error == "invalid_hint_bounds")
                    }.id(hintRevision)
                    Text(label("plan_hint_modes_help")).font(.footnote).foregroundStyle(.secondary)
                    Text(label("hint_bounds_help")).font(.footnote).foregroundStyle(.secondary)
                    if let ranges = archived?.ranges {
                        Button(label("plan_import_legacy_hints")) { preview = ranges }
                            .accessibilityIdentifier("preview-archived-hints")
                    }
                }
                Section(label("plan_alert_methods")) {
                    Toggle(label("hint_sound"),isOn:$session.draft.sound).accessibilityIdentifier("plan-sound")
                    Toggle(label("hint_vibration"),isOn:$session.draft.vibration).accessibilityIdentifier("plan-vibration")
                }
                Section {
                    ForEach(Array(session.draft.stages.enumerated()),id:\.element.id) { i, stage in
                        HStack {
                            Button { field = nil; session.editing = StageEditSession(stage) } label: {
                                VStack(alignment:.leading,spacing:4) {
                                    Text("\(i + 1). " + Stage.name(stage.kind)).bold()
                                    Text(stage.description + (stage.percent.map { " · \($0)%" } ?? "")).foregroundStyle(.secondary)
                                    Text(hintSummary(stage))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                            }.accessibilityIdentifier("stage-\(i)")
                            Menu {
                                Button(label("stage_move_up")) { move(stage.id,-1) }.disabled(i == 0)
                                Button(label("stage_move_down")) { move(stage.id,1) }.disabled(i == session.draft.stages.count-1)
                                Button(label("remove_step"),role:.destructive) { session.draft.stages.removeAll { $0.id == stage.id } }
                                    .disabled(session.draft.stages.count == 1)
                            } label: { Image(systemName:"ellipsis.circle").frame(width:44,height:44) }.accessibilityLabel(label("more_actions")).accessibilityIdentifier("stage-actions-\(i)")
                        }.buttonStyle(.borderless)
                    }.onMove { session.draft.stages.move(fromOffsets:$0,toOffset:$1) }
                    Button { field = nil; session.editing = StageEditSession(Stage(target:60)) } label: { Label(label("add_step"),systemImage:"plus") }
                        .disabled(session.draft.stages.count >= 200).accessibilityIdentifier("add-step")
                } header: {
                    Text(label("stage_overview") + " · " + String(session.draft.stages.count))
                } footer: {
                    Text(label("plan_control_help")).accessibilityIdentifier("plan-control-help")
                }
            }.scrollDismissesKeyboard(.immediately)
                .navigationTitle(label("plan_edit")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) {
                        Button(label("cancel")) { if session.draft == session.original { dismiss() } else { discard = true } }
                    }
                }
                .safeAreaInset(edge:.bottom) {
                    EditorFooter(focus:$field,prefix:"plan",error:error.map { label($0) })
                }
                .onChange(of:validRanges) { valid in
                    if valid && error == "invalid_hint_bounds" { error = nil }
                }
                .alert(label("plan_unsaved"),isPresented:$discard) {
                    Button(label("plan_discard"),role:.destructive) { dismiss() }
                    Button(label("plan_keep_editing"),role:.cancel) {}
                }
                .alert(label("plan_import_legacy_hints"),isPresented:Binding(
                    get:{ preview != nil },set:{ if !$0 { preview = nil } }
                ),presenting:preview) { values in
                    Button(label("cancel"),role:.cancel) {}
                    Button(label("confirm")) {
                        guard values == archived?.ranges else { error = "plan_stale_user"; return }
                        values.apply(to:&session.draft)
                        hintRevision += 1
                    }.accessibilityIdentifier("apply-archived-hints")
                } message: { values in
                    Text([label("plan_import_legacy_help"),
                          label(StageOptions.rateKey(machine))+" · "+values.frequency.text(StageOptions.rateUnit(machine)),
                          label("heart_rate")+" · "+values.heart.text("bpm")].joined(separator:"\n"))
                }
                .sheet(item:$session.editing) { edit in
                    let options = StageOptions(machine:machine,original:edit.original,
                                               connectedMachine:model.connected ? model.machine : nil,
                                               family:model.family,scale:model.scale)
                    StageEditor(session:edit,options:options,imperial:model.preferences.imperial,
                                plan:session.draft,rowingTarget:archived?.rowingTarget,
                                adding:!session.draft.stages.contains(where: { $0.id == edit.original.id }),
                                save:session.apply)
                }
        }.interactiveDismissDisabled(session.draft != session.original)
    }

    private func hintSummary(_ stage:Stage) -> String {
        let frequency = label(StageOptions.rateKey(machine)) + " · " + stage.frequency.modeLabel
        let heart = label("heart_rate") + " · " + stage.heart.modeLabel
        return frequency + " / " + heart
    }

    private func move(_ id:String,_ by:Int) {
        guard let i = session.draft.stages.firstIndex(where:{ $0.id == id }), session.draft.stages.indices.contains(i+by) else { return }
        session.draft.stages.swapAt(i,i+by)
    }
    private func save() {
        field = nil
        session.draft.title = session.draft.title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !model.identityLocked, session.draft.owner == model.current?.id else { error = "plan_stale_user"; return }
        guard validRanges else { error = "invalid_hint_bounds"; return }
        guard session.draft.valid else { error = "invalid_input"; return }
        var updated = session.draft
        updated.assignMissingStageIDs()
        if model.updateLibrary({ library in
            let previous = library.plans.first { $0.id == session.draft.id }
            guard previous == (session.existing ? session.original : nil) else { throw UserLibrary.Problem.stale }
            try library.save(updated)
        }) { saved(updated); dismiss() } else { error = "storage_failed" }
    }
}

private struct StageEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: StageEditSession
    let options:StageOptions
    private var machine:String { options.machine }
    let imperial: Bool
    let plan:Program
    let rowingTarget:Int?
    @State private var importCadence = false
    @State private var cadenceRevision = 0
    let adding: Bool
    let save: (Stage) -> Void
    @State private var discard = false
    @State private var failed = false
    @FocusState private var field:String?
    private func commit() {
        field = nil
        var result = session.draft
        if !session.resistanceOn { result.percent = nil }
        if !session.speedOn { result.speed = nil }
        if !session.inclineOn { result.incline = nil }
        guard session.resistanceOn == (result.percent != nil),session.speedOn == (result.speed != nil),
              session.inclineOn == (result.incline != nil),result.valid(machine) else { failed = true; return }
        save(result)
        dismiss()
    }

    private var invalidRanges:Bool { !session.draft.frequency.valid() || !session.draft.heart.valid(heart:true) }
    private var validationMessage:String? {
        if invalidRanges { return label("invalid_hint_bounds") }
        if !session.draft.target.isFinite || session.draft.target <= 0 || session.draft.target > 86400 {
            return Stage.unit(session.draft.condition) + " · > 0, ≤ 86400"
        }
        if session.resistanceOn && !(0...100).contains(session.draft.percent ?? -1) {
            return label("resistance_percent") + " · 0–100"
        }
        if session.speedOn && !(0...100).contains(session.draft.speed ?? -1) {
            return label("stage_speed_target") + (imperial ? " · 0–223.69 mph" : " · 0–360 km/h")
        }
        if session.inclineOn && !(-100...100).contains(session.draft.incline ?? -101) {
            return label("stage_incline_target") + " · −100–100"
        }
        return nil
    }

    @ViewBuilder private var targets:some View {
        if machine == "TREADMILL" {
            Section(label("plan_control_manual")) {
                Toggle(label("stage_speed_target"),isOn:$session.speedOn).accessibilityIdentifier("enable-speed")
                if session.speedOn {
                    let scale = imperial ? 2.236936292 : 3.6
                    DecimalInput(title:label("stage_speed_target") + (imperial ? " · mph" : " · km/h"),
                                 value:Binding(get:{ session.draft.speed.map { $0*scale } },set:{ session.draft.speed = $0.map { $0/scale } }),
                                 identifier:"stage-speed",focus:$field)
                }
                if options.incline {
                    Toggle(label("stage_incline_target"),isOn:$session.inclineOn).accessibilityIdentifier("enable-incline")
                    if session.inclineOn {
                        DecimalInput(title:label("stage_incline_target"),value:$session.draft.incline,negative:true,identifier:"stage-incline",focus:$field)
                    }
                }
                Text(label("plan_treadmill_help")).font(.footnote)
            }
        } else if options.resistance {
            Section(label("resistance_percent")) {
                Toggle(label("target"),isOn:$session.resistanceOn).accessibilityIdentifier("enable-resistance")
                if session.resistanceOn {
                    DecimalInput(title:label("resistance_percent"),value:Binding(
                        get:{ session.draft.percent.map(Double.init) },
                        set:{ session.draft.percent = $0.map { (0...100).contains($0) && $0.rounded() == $0 ? Int($0) : -1 } }),
                        identifier:"stage-resistance",focus:$field)
                    if let p = session.draft.percent,(0...100).contains(p),let scale = options.scale {
                        let level = scale.target(p)
                        Text(label("mapped_target",number(level),scale.percent(level))).foregroundStyle(Color.accentColor)
                    }
                } else { Text(label("stage_unset")).foregroundStyle(.secondary) }
            }
        }
    }

    var body: some View {
        NavigationStack {
            EditorForm(prefix:"stage",frequency:session.draft.frequency,heart:session.draft.heart,save:commit) {
                Section {
                    Picker(label("stage_kind"),selection:$session.draft.kind) {
                        ForEach(Stage.kinds,id:\.self) { Text(Stage.name($0)).tag($0) }
                    }.accessibilityIdentifier("stage-kind").onChange(of:session.draft.kind) { kind in
                        guard adding && !session.hintsEdited else { return }
                        let mode = kind == "COOLDOWN" || kind == "RECOVERY" ? "OFF" : "FOLLOW_PLAN"
                        session.draft.heart.mode = mode
                        session.draft.frequency.mode = mode
                    }
                    Picker(label("stage_end"),selection:$session.draft.condition) {
                        ForEach(Stage.conditions.filter { $0 != "STROKES" || machine == "ROWER" },id:\.self) {
                            Text(Stage.unit($0)).tag($0)
                        }
                    }.accessibilityIdentifier("stage-end")
                    DecimalInput(title:Stage.unit(session.draft.condition),
                                 value:Binding(get:{ session.draft.target },set:{ session.draft.target = $0 ?? 0 }),identifier:"stage-target",focus:$field)
                } footer: { Text(label("stage_type_help")) }
                targets
                Section {
                    RangeFields(title:label(options.rateKey),bounds:$session.draft.frequency,unit:options.rateUnit,focus:$field,defaults:plan.frequency,
                                errorInFooter:failed && invalidRanges) {
                        session.hintsEdited = true
                    }.id(cadenceRevision)
                    if let rowingTarget {
                        Button(label("stage_import_cadence")) { importCadence = true }
                            .accessibilityIdentifier("preview-cadence")
                            .alert(label("stage_import_cadence"),isPresented:$importCadence) {
                                Button(label("cancel"),role:.cancel) {}
                                Button(label("confirm")) {
                                    let target = Double(rowingTarget)
                                    session.draft.frequency = Bounds(mode:"CUSTOM",lower:target,upper:target)
                                    session.hintsEdited = true
                                    cadenceRevision += 1
                                }
                            } message: { Text("\(rowingTarget) spm") }
                    }
                    RangeFields(title:label("heart_rate"),bounds:$session.draft.heart,unit:"bpm",focus:$field,defaults:plan.heart,
                                errorInFooter:failed && invalidRanges) {
                        session.hintsEdited = true
                    }
                } footer: { Text(label("hint_bounds_help")) }
            }.scrollDismissesKeyboard(.immediately)
                .navigationTitle(label("stage_edit")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) {
                        Button(label("cancel")) { if !session.changed { dismiss() } else { discard = true } }
                    }
                }
                .safeAreaInset(edge:.bottom) {
                    EditorFooter(focus:$field,prefix:"stage",error:failed ? validationMessage : nil)
                }
                .alert(label("plan_unsaved"),isPresented:$discard) {
                    Button(label("plan_discard"),role:.destructive) { dismiss() }
                    Button(label("plan_keep_editing"),role:.cancel) {}
                }
        }.interactiveDismissDisabled(session.changed)
    }
}

private struct EditorForm<Content:View>:View {
    let prefix:String
    let frequency:Bounds
    let heart:Bounds
    let save:()->Void
    @ViewBuilder let content:()->Content

    var body:some View {
        ScrollViewReader { proxy in
            Form(content:content)
                .toolbar {
                    ToolbarItem(placement:.confirmationAction) {
                        Button(label("save")) {
                            save()
                            // The pinned error changes the visible height. Reveal both
                            // limits after layout, only on Save, never while typing.
                            let target:String
                            if !frequency.valid() { target = prefix + "-rate" }
                            else if !heart.valid(heart:true) { target = prefix + "-heart" }
                            else { return }
                            DispatchQueue.main.async { proxy.scrollTo(target,anchor:.center) }
                        }.accessibilityIdentifier("save-"+prefix)
                    }
                }
        }
    }
}

// Keep dismissal available on a decimal pad and with a hardware keyboard.
// The two nested forms must not install competing keyboard toolbars.
private struct EditorFooter: View {
    let focus:FocusState<String?>.Binding
    let prefix:String
    let error:String?
    var body:some View {
        if error != nil || focus.wrappedValue != nil {
            HStack(spacing:12) {
                if let error {
                    Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
                        .accessibilityIdentifier(prefix+"-error")
                }
                Spacer(minLength:0)
                if focus.wrappedValue != nil {
                    Button { focus.wrappedValue = nil } label: {
                        Label("ok",systemImage:"keyboard.chevron.compact.down")
                            .labelStyle(.iconOnly).frame(minWidth:44,minHeight:44)
                    }.accessibilityIdentifier(prefix+"-keyboard-done")
                }
            }.padding(.horizontal).padding(.vertical,5).background(.regularMaterial)
        }
    }
}

struct DecimalInput: View {
    let title: String
    @Binding var value: Double?
    var negative = false
    let identifier:String
    let focus:FocusState<String?>.Binding
    @State private var raw: String?
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.subheadline)
            TextField("—",text:Binding(get:{ raw ?? value.map { number($0,6) } ?? "" },set:{
                raw = $0
                value = $0.isEmpty ? nil : (numeric($0) ?? .nan)
            })).keyboardType(negative ? .numbersAndPunctuation : .decimalPad)
                .focused(focus,equals:identifier)
                .textFieldStyle(.roundedBorder).accessibilityLabel(title).accessibilityIdentifier(identifier)
                .frame(minHeight:44)
        }
    }
}

private struct RangeFields: View {
    let title: String
    @Binding var bounds: Bounds
    let unit:String
    let focus:FocusState<String?>.Binding
    var defaults:Bounds?
    var errorInFooter = false
    var changed: () -> Void = {}
    private var field:String {
        (defaults == nil ? "plan-" : "stage-") + (unit == "bpm" ? "heart" : "rate")
    }
    var body: some View {
        Picker(title+" · "+unit,selection:Binding(get:{ bounds.mode },set:{
            changed()
            bounds.mode = $0
        })) {
            if defaults != nil { Text(label("stage_follow")).tag("FOLLOW_PLAN") }
            Text(label("stage_custom")).tag("CUSTOM")
            Text(label("stage_off")).tag("OFF")
        }.accessibilityIdentifier(field + "-mode").accessibilityValue(bounds.modeLabel)
            .id(field)
        if bounds.enabled {
            DecimalInput(title:label("hint_lower") + " · " + unit,value:$bounds.lower,identifier:field + "-lower",focus:focus)
            DecimalInput(title:label("hint_upper") + " · " + unit,value:$bounds.upper,identifier:field + "-upper",focus:focus)
        }
        if !bounds.valid(heart:unit == "bpm") {
            // After a failed save the footer shows the same explanation even
            // if this row scrolls off screen. Avoid announcing it twice.
            if !errorInFooter {
                Text(label("invalid_hint_bounds")).foregroundStyle(.red).accessibilityIdentifier(field + "-error")
            }
        } else if !bounds.enabled,let defaults {
            let effective = bounds.resolved(defaults)
            Text(effective.valid(heart:unit == "bpm") ? effective.text(unit) : label("invalid_hint_bounds"))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
