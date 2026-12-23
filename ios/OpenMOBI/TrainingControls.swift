import SwiftUI

extension TrainingModel {
    var levelKey:String? {
        guard level(for:100) != nil else { return nil }
        if demo { return "demo."+machine }
        return equipment.map { machine+"."+$0.item.id.uuidString }
    }
    var levels:[Double] {
        guard let key = levelKey,let scale else { return [] }
        return (preferences.quickLevels[key] ?? []).filter { scale.contains($0) }
    }
}

struct PresetEdit: Identifiable {
    let id = UUID()
    let session: UUID
    let window: UUID?
    let user:String?
    let key:String
    let levels:[Double]
    let scale:ResistanceScale

    static func parse(_ input:String,scale:ResistanceScale = .demo) -> [Double]? {
        let raw = input.trimmingCharacters(in:.whitespacesAndNewlines)
        if raw.isEmpty { return [] }
        let fields = raw.replacingOccurrences(of:"，",with:",").components(separatedBy:",")
        let values = fields.compactMap(numeric)
        guard fields.count <= 4, values.count == fields.count, Set(values).count == fields.count,
              values.allSatisfy(scale.contains) else { return nil }
        return values
    }
}

// Keep the full command available to VoiceOver and the large content
// viewer even when the action row only has space for a short name or icon.
struct TrainingActionTitle:View {
    let title:String
    let symbol:String
    var brief:String? = nil

    var body:some View {
        ViewThatFits(in:.horizontal) {
            Text(title).fixedSize()
            if let brief,brief != title { Text(brief).fixedSize() }
            Image(systemName:symbol).imageScale(.medium)
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth:.infinity,minHeight:44)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(Text(title))
        .accessibilityShowsLargeContentViewer { Label(title,systemImage:symbol) }
    }
}

struct PresetEditor:View {
    struct Suspended {
        let edit:PresetEdit
        let text:String
        let invalid:Bool
    }

    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dismiss) private var dismiss
    let edit:PresetEdit
    @State private var text:String
    @State private var invalid = false
    @Binding private var suspended:Suspended?
    init(edit:PresetEdit,suspended:Binding<Suspended?>) {
        self.edit = edit
        _suspended = suspended
        if let previous = suspended.wrappedValue,previous.edit.session == edit.session,previous.edit.window == edit.window,
           previous.edit.user == edit.user,previous.edit.key == edit.key,previous.edit.scale == edit.scale,
           previous.edit.levels == edit.levels {
            _text = State(initialValue:previous.text)
            _invalid = State(initialValue:previous.invalid)
        } else {
            _text = State(initialValue:edit.levels.map { $0.rounded() == $0 ? String(Int($0)) : String($0) }.joined(separator:", "))
        }
    }
    private func restoreWorkout(_ target:UUID?) {
        guard let target,target == edit.window else { return }
        if valid { suspended = Suspended(edit:edit,text:text,invalid:invalid) }
        dismiss()
    }
    private var valid:Bool {
        model.scale == edit.scale && model.levelKey == edit.key && model.current?.id == edit.user && model.owner == edit.window &&
            model.displayID == edit.session && model.inUse
    }
    var body:some View {
        NavigationStack {
            Form {
                Text(label("preset_help"))
                Text(label("range_format",number(edit.scale.minimum),number(edit.scale.maximum)))
                TextField(label("preset_values"),text:$text).autocorrectionDisabled()
                    .accessibilityIdentifier("preset-input")
                    .onChange(of:text) { _ in invalid = false }
                if invalid {
                    Text(label("invalid_presets")).foregroundStyle(.red)
                        .accessibilityIdentifier("preset-error")
                }
                if !valid { Text(label("connection_lost")) }
            }
            .navigationTitle(label("resistance_presets")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button(label("save")) {
                        guard valid else { return }
                        guard let parsed = PresetEdit.parse(text,scale:edit.scale) else {
                            invalid = true
                            return
                        }
                        if model.updateLibrary({ $0.preferences.quickLevels[edit.key] = parsed }) { dismiss() }
                    }.disabled(!valid).accessibilityIdentifier("save-presets")
                }
            }
        }.onAppear {
            suspended = nil
            restoreWorkout(model.restoreWindow)
        }.onChange(of:model.restoreWindow,perform:restoreWorkout)
    }
}

struct ResistanceFeedback:View {
    @EnvironmentObject private var model:TrainingModel
    let feedback:Feedback
    let now:TimeInterval
    var body:some View {
        let phase = feedback.phase(at:now)
        let color:Color = phase == .failed ? .red : phase == .unconfirmed ? .orange :
            phase == .sending || phase == .awaiting ? .accentColor : .secondary
        VStack(alignment:.leading,spacing:6) {
            Text(loc("target")+" \(number(feedback.target)) · "+loc(phase.rawValue)).font(.subheadline.weight(.medium))
                .accessibilityIdentifier("feedback")
            if phase == .unconfirmed {
                Text(label(Feedback.unconfirmedHint(machine:model.machine))).font(.footnote)
                    .accessibilityIdentifier("feedback-hint")
            }
            if phase == .writeOnly { Text(label("resistance_commanded_help")).font(.footnote) }
            if phase == .failed { Text(label("control_send_failed")).font(.footnote) }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            .background(color.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
    }
}

// SwiftUI supplies a release animation to the pressed button alone. When
// feedback inserts a row, that button must follow the grid immediately.
private struct QuickLevelStyle:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let selected:Bool

    func makeBody(configuration:Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius:14)
        let accent = enabled ? Color.accentColor : Color.secondary
        let fill = selected ? accent.opacity(0.12) : Color.clear
        configuration.label
            .foregroundStyle(accent)
            .padding(.horizontal,4)
            .frame(maxWidth:.infinity,minHeight:46)
            .background(configuration.isPressed ? accent.opacity(0.24) : fill,in:shape)
            .overlay { shape.strokeBorder(selected ? accent : Color(uiColor:.separator),lineWidth:selected ? 2 : 0.7) }
            .contentShape(shape)
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
    }
}

// A readable range can describe a measurement without allowing a write.
// Keep this view independent of the slider, presets and manual control queue.
struct ReadOnlyResistance:View {
    @EnvironmentObject private var model:TrainingModel
    @State private var showHelp = false

    private var reading:String {
        guard let value = model.live?.resistance, value.isFinite else { return "—" }
        if let scale = model.measurementScale,scale.contains(value) {
            return label("stage_level",number(value),scale.percent(value))
        }
        return label("resistance_level",number(value))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Button {
                showHelp = true
            } label: {
                HStack {
                    Text(label("resistance_control")).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName:"info.circle").accessibilityHidden(true)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.accessibilityIdentifier("read-only-level-help")
            LabeledContent(label("actual_resistance"),value:reading)
                .monospacedDigit().accessibilityIdentifier("read-only-level")
            Text(label("control_unavailable")).font(.footnote).foregroundStyle(.secondary)
        }
        .alert(label("resistance_control"),isPresented:$showHelp) {
            Button(label("close"),role:.cancel) {}
        } message: {
            if model.equipment?.decoder?.feedbackExpected == true {
                Text(label("resistance_feedback_help"))
            } else {
                Text(label("read_only")+"\n"+label("control_unavailable"))
            }
        }
    }
}

struct LevelControls:View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dynamicTypeSize) private var type
    @Binding var edit:PresetEdit?
    var compact = false
    var spacious = false
    @State private var adjusting:Double?
    @State private var help = false
    private var scale:ResistanceScale { model.scale ?? .demo }
    private var current:Double { adjusting ?? model.controlLevel ?? scale.minimum }
    private var inlineFeedback: Bool {
        (spacious || compact) && !type.isAccessibilitySize && adjusting == nil && model.feedback?.phase(at:model.now) == .matched
    }
    private var writeOnly:Bool {
        model.feedback?.readable == false || model.equipment?.decoder?.feedbackExpected == false
    }
    private var shown:Double? {
        guard writeOnly else { return model.live?.resistance }
        // Only a completed write may replace the last setpoint. This is never
        // a sensor reading and is not copied to the recorded measurements.
        if let result = model.feedback, result.phase(at:model.now) == .writeOnly { return result.target }
        return model.equipment?.commanded
    }
    private var selection:Binding<Double> {
        Binding(get:{ Double(scale.index(current)) },set:{ adjusting = scale.value(at:Int($0.rounded())) })
    }
    private var automaticMode:some View {
        Toggle(label("automatic_mode"),isOn:Binding(get:{model.automatic},set:model.setAutomatic))
            .font(.footnote.weight(.medium)).tint(.accentColor)
            .fixedSize(horizontal:false,vertical:true)
            .padding(.leading,10).padding(.trailing,4).padding(.vertical,4)
            .background(Color.accentColor.opacity(0.08),in:Capsule())
            .disabled(!model.canWrite && !model.automatic)
            .accessibilityIdentifier("automatic")
    }
    private var levelHelp:some View {
        Button { help.toggle() } label: {
            Image(systemName:"info.circle").frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel(label(writeOnly ? "resistance_commanded" : "resistance_control"))
            .accessibilityIdentifier("level-help")
    }
    @ViewBuilder private var levelHeader:some View {
        let hasPlan = model.recorder?.workout.program != nil && model.recorder?.workout.position?.finished == nil
        let title = Text(label(writeOnly ? "resistance_commanded" : (hasPlan && !spacious ? "resistance" : "resistance_control")))
            .font((spacious ? Font.body : .subheadline).weight(.semibold))
            .fixedSize(horizontal:false,vertical:true)
            .accessibilityIdentifier("level-title")
        if type.isAccessibilitySize {
            VStack(alignment:.leading) {
                title
                if hasPlan { automaticMode }
                levelHelp
            }
        } else if hasPlan {
            // A landscape phone can have less space here than in portrait.
            // Measure both translations before sharing a row with the switch.
            ViewThatFits(in:.horizontal) {
                HStack(spacing:6) {
                    title.fixedSize()
                    Spacer(minLength:0)
                    automaticMode.fixedSize()
                    levelHelp
                }
                VStack(alignment:.leading,spacing:0) {
                    title
                    HStack(spacing:6) { automaticMode; levelHelp }
                }
            }
        } else {
            HStack(spacing:6) { title; Spacer(minLength:0); levelHelp }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:compact ? 1 : 4) {
            levelHeader
            .alert(label("resistance_control"),isPresented:$help) {
                Button(label("close"),role:.cancel) {}
            } message: {
                Text(label(writeOnly ? "resistance_commanded_help" : "resistance_feedback_help"))
            }
            HStack {
                adjust(-1)
                Spacer()
                VStack(spacing:1) {
                    Text(shown.map { label("resistance_level",number($0)) } ?? "—")
                        .font(type.isAccessibilitySize ? .title2.bold() : .system(size:spacious ? 38 : compact ? 27 : 32,weight:.bold))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                        .accessibilityIdentifier("level-value")
                    if writeOnly {
                        Text(label("set_resistance")+(shown.map { " · "+String(scale.percent($0))+"%" } ?? " · —"))
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let actual = model.live?.resistance {
                        Text(label("actual_resistance")+" · \(scale.percent(actual))%")
                            .font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel(label("actual_resistance")+" · "+label("stage_level",number(actual),scale.percent(actual)))
                            .accessibilityIdentifier("reported-level")
                    } else { Text("noReading").font(.caption) }
                }.multilineTextAlignment(.center)
                Spacer()
                adjust(1)
            }
            Slider(value:selection,in:0...Double(scale.steps),step:1,onEditingChanged:{ active in
                if !active, let value = adjusting { adjusting = nil; model.adjust(to:value) }
            }) { Text(label("resistance_slider")) }.disabled(!model.canWrite).accessibilityIdentifier("level-slider")
             .accessibilityValue(Text(number(current)))
             .accessibilityAdjustableAction { direction in model.change(direction == .increment ? 1 : -1) }
             .onChange(of:model.canWrite) { available in if !available { adjusting = nil } }
            HStack {
                Text(number(scale.minimum))
                Spacer(minLength:4)
                if let adjusting {
                    Text(label("slider_target",number(adjusting),scale.percent(adjusting)))
                        .monospacedDigit().foregroundStyle(.tint).accessibilityIdentifier("slider-preview")
                    Spacer(minLength:4)
                } else if inlineFeedback,let feedback = model.feedback {
                    Text(loc("target")+" \(number(feedback.target)) · "+loc("matched"))
                        .font(.caption.weight(.medium)).accessibilityIdentifier("feedback").id("targetFeedback")
                    Spacer(minLength:4)
                }
                Text(number(scale.maximum))
            }.font(.caption).foregroundStyle(.secondary)
            if !inlineFeedback { result }
            Divider()
            let presetLayout = type.isAccessibilitySize ?
                AnyLayout(VStackLayout(alignment:.leading,spacing:4)) :
                AnyLayout(HStackLayout())
            presetLayout {
                Text(label("resistance_presets")).font(.subheadline.weight(.medium))
                if !type.isAccessibilitySize { Spacer() }
                Button {
                    guard let key = model.levelKey else { return }
                    edit = PresetEdit(session:model.displayID,window:model.owner,user:model.current?.id,key:key,levels:model.levels,scale:scale)
                } label: {
                    Text(label("edit")).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("edit-presets")
            }
            if model.levels.isEmpty { Text(label("preset_empty")).font(.subheadline).foregroundStyle(.secondary) }
            else {
                let count = type.isAccessibilitySize ? 1 : model.levels.count
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(minimum:0),spacing:8),count:count)) {
                    ForEach(model.levels,id:\.self) { value in
                        let selected = shown.map { abs($0-value) < scale.increment/2 } ?? false
                        Button {
                            var transaction = Transaction(animation:nil)
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { model.adjust(to:value) }
                        } label: {
                            Text(number(value)).bold().monospacedDigit()
                        }.buttonStyle(QuickLevelStyle(selected:selected))
                            .disabled(!model.canWrite)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("preset-"+number(value))
                    }
                }
            }
        }
    }
    @ViewBuilder private var result: some View {
        if let f = model.feedback {
            ResistanceFeedback(feedback:f,now:model.now).id("targetFeedback")
        }
    }

    private func adjust(_ step:Int) -> some View {
        Button { model.change(step) } label: {
            Image(systemName:step == 1 ? "plus" : "minus")
                .font(.headline).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width:spacious ? 60 : 44,height:spacious ? 60 : 44)
                .background(.tint,in:Circle()).foregroundStyle(.white)
        }.disabled(!model.canWrite || scale.next(current,step) == nil)
            .opacity(model.canWrite && scale.next(current,step) != nil ? 1 : 0.4)
            .accessibilityLabel(loc(step < 0 ? "less" : "more")).accessibilityIdentifier(step < 0 ? "less" : "more")
    }
}

struct CompletedPlanSummary:View {
    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dynamicTypeSize) private var type
    let recording:Recorder
    let compact:Bool
    private var w:Workout { recording.workout }
    private var finalMetric:String {
        switch w.machine {
        case "JUMP_ROPE": return "jump_count"
        case "DUMBBELL": return "repetitions"
        default: return "distance"
        }
    }
    private func metric(_ key:String) -> some View {
        let value = MetricValue.reading(key,machine:w.machine,family:w.family,live:nil,
            session:w,totals:recording.recent.last?.value,imperial:model.preferences.imperial)
        return VStack(spacing:5) {
            Text(value.visible).font(.title2.bold()).monospacedDigit()
                .accessibilityLabel(Text(value.spoken))
            Text(label(key)).font(.caption).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).frame(maxWidth:.infinity)
            .accessibilityElement(children:.combine).accessibilityIdentifier("completion-"+key)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:compact ? 6 : 14) {
            Label(label("plan_finished"),systemImage:"checkmark.circle.fill")
                .font(.title2.bold()).foregroundStyle(.primary,.green).accessibilityAddTraits(.isHeader)
            Text(completionSubtitle(w.workoutName ?? w.program?.name ?? "",stages:w.program?.stages.count ?? 0))
                .foregroundStyle(.secondary)
            Divider()
            Text(elapsed(w.elapsed)).font(.largeTitle.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth:.infinity).accessibilityIdentifier("elapsed").accessibilityValue(model.displayTestStatus)
            Text(label("duration")).font(.caption).frame(maxWidth:.infinity).foregroundStyle(.secondary)
            if type.isAccessibilitySize {
                metric("calories")
                metric(finalMetric)
            } else {
                HStack(alignment:.top,spacing:8) { metric("calories"); metric(finalMetric) }
            }
        }
    }
}

struct StageCard:View {
    @EnvironmentObject private var model:TrainingModel
    @State private var showingStages = false
    let w:Workout
    let program:Program
    let position:StageProgress
    var compact = false
    var instrumentWidth:CGFloat? = nil
    var panelHeight:CGFloat? = nil
    private var miles:Bool { model.preferences.imperial }
    private var title: some View {
        Text(program.builtin ? program.name : (w.workoutName ?? program.name))
            .font(compact ? .subheadline.bold() : .headline).accessibilityIdentifier("active-plan-name")
    }
    var body:some View {
        if let stage = w.currentStage {
            VStack(alignment:.leading,spacing:compact ? 4 : 9) {
                // Use the localized built-in name on the live card. The session
                // keeps its original title for history and exports.
                if (instrumentWidth == nil && !compact) || position.finished != nil { title }
                if let finished = position.finished {
                    Text(label(position.pending ? "plan_finished" : "manual_continuation")).font(.headline).foregroundStyle(.green)
                    LabeledContent(label("plan_time"),value:elapsed(finished))
                    if !position.pending {
                        LabeledContent(label("manual_time"),value:elapsed(w.elapsed-finished))
                        Text(label("plan_same_record")).font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    let stagesTitle = program.stages.count == 1 ? label("stage_details") : label("view_all_stages",program.stages.count)
                    if let width = instrumentWidth {
                        progressPanel(stage,width:width,stagesTitle:stagesTitle)
                    } else {
                        Button { showingStages = true } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:2) {
                                    if compact { title.foregroundStyle(.primary) }
                                    Text(label("stage_format",position.index+1,program.stages.count) + " · " + Stage.name(stage.kind))
                                        .font(compact ? .subheadline : .body)
                                }.multilineTextAlignment(.leading)
                                Spacer()
                                ViewThatFits(in:.horizontal) {
                                    if !compact {
                                        Label(stagesTitle,systemImage:"list.bullet").font(.subheadline).fixedSize()
                                    }
                                    Image(systemName:"list.bullet")
                                }
                            }.frame(minHeight:44).contentShape(Rectangle())
                        }.accessibilityHint(stagesTitle).accessibilityIdentifier("stage-overview")
                        ProgressView(value:w.progress)
                        if let percent = w.stageProgressPercent {
                            LabeledContent(label("stage_progress")) {
                                Text("\(percent)%").monospacedDigit().accessibilityIdentifier("stage-progress-percent")
                            }
                        }
                        LabeledContent(label("stage_remaining"),value:w.remaining)
                            .accessibilityIdentifier("stage-remaining")
                        let goal = w.displaysPlanTarget(automatic:model.automatic) ? target(stage) : label("manual")
                        Text(label("current_target")+" · "+goal).font(.headline)
                            .accessibilityIdentifier("stage-current-target")
                        if position.index+1 < program.stages.count {
                            let next = program.stages[position.index+1]
                            Text(label("stage_next")+" · "+Stage.name(next.kind)+" · "+next.description+" · "+target(next))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal,showsIndicators:true) {
                                HStack(spacing:8) {
                                    ForEach(Array(program.stages.enumerated()),id:\.element.id) { i,step in
                                        Button { showingStages = true } label: {
                                        VStack(alignment:.leading,spacing:4) {
                                            Text("\(i+1) · "+Stage.name(step.kind)).bold()
                                            Text(step.description).monospacedDigit()
                                            Text(target(step))
                                        }.font(.footnote).padding(10).fixedSize()
                                            .background(Color.accentColor.opacity(i == position.index ? 0.17 : 0.035),in:RoundedRectangle(cornerRadius:10))
                                        }.buttonStyle(.plain)
                                            .accessibilityAddTraits(i == position.index ? .isSelected : []).id(step.id)
                                    }
                                }
                            }.fixedSize(horizontal:false,vertical:true).onChange(of:stage.id) { proxy.scrollTo($0,anchor:.center) }
                                .onAppear { proxy.scrollTo(stage.id,anchor:.center) }
                        }
                    }
                    if w.machine == "TREADMILL" { Text(label("plan_treadmill_help")).font(.footnote) }
                    if w.machine == "ROWER" && model.scale == nil { Text(label("plan_rower_help")).font(.footnote) }
                    let f = stage.frequency.resolved(program.frequency), h = stage.heart.resolved(program.heart)
                    if f.enabled || h.enabled {
                        if f.enabled {
                            range(label("hint_frequency"),f,w.machine == "ROWER" || w.machine == "TREADMILL" ? "spm" : "rpm",
                                  model.hints.frequency.position)
                        }
                        if h.enabled { range(label("heart_rate"),h,"bpm",model.hints.heart.position) }
                        mute
                    }
                }
            }.sheet(isPresented:$showingStages) { stageList }
                .onChange(of:model.restoreWindow) { if $0 != nil { showingStages = false } }
                .onChange(of:position.finished) { if $0 != nil { showingStages = false } }
                .onChange(of:model.owner) { _ in showingStages = false }
        }
    }
    private func progressPanel(_ stage:Stage,width:CGFloat,stagesTitle:String) -> some View {
        let broad = width >= 500 && !compact
        let large = broad && (panelHeight ?? .infinity) >= 468
        let showAll = broad && (panelHeight ?? .infinity) >= 368
        let clockSize: CGFloat = large ? min(152,width * 0.23) : broad ? 112 : compact ? 50 : 60
        let goal = w.displaysPlanTarget(automatic:model.automatic) ? target(stage) : label("manual")
        let running = model.recorder?.running == true
        return VStack(alignment:.leading,spacing:large ? 14 : 4) {
            HStack {
                Text(label(running ? "workout_progress" : "paused")).foregroundStyle(.secondary)
                Spacer(minLength:6)
                if broad || !running {
                    title.lineLimit(1).minimumScaleFactor(0.75)
                }
            }.font(large ? .headline : .caption)
            HStack(spacing:large ? 18 : 10) {
                VStack(alignment:.leading,spacing:2) {
                    Text(recordDuration(w.elapsed))
                        .font(.system(size:clockSize,weight:.bold))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.34)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .accessibilityIdentifier("elapsed").accessibilityValue(model.displayTestStatus)
                    Text(label("current_target")).font(large ? .body : .caption).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(goal).font(large ? .title.bold() : .headline).lineLimit(2).minimumScaleFactor(0.67)
                        .accessibilityLabel(label("current_target")+" · "+goal)
                        .accessibilityIdentifier("stage-current-target")
                }
                Divider()
                VStack(alignment:.leading,spacing:large ? 7 : 2) {
                    Text(label("stage_label")).foregroundStyle(.secondary)
                    Text("\(position.index+1) / \(program.stages.count)")
                        .font(broad ? .largeTitle.bold() : .title2.bold()).minimumScaleFactor(0.65).lineLimit(1)
                    Text(label(w.stageProgressPercent == nil ? "stage_remaining" : "stage_progress"))
                        .foregroundStyle(.secondary)
                    if let percent = w.stageProgressPercent {
                        Text("\(percent)%").font(large ? .title.bold() : .headline)
                            .accessibilityIdentifier("stage-progress-percent")
                    }
                    Text(w.liveRemaining)
                        .font(broad ? .title.bold() : .headline).lineLimit(1).minimumScaleFactor(0.58)
                        .accessibilityIdentifier("stage-remaining")
                }.monospacedDigit().font(large ? .body : .caption)
                    .frame(width:width*0.31,alignment:.leading)
            }.fixedSize(horizontal:false,vertical:true)
                .frame(minHeight:broad ? panelHeight.map { max(130,$0-(large ? 268 : showAll ? 188 : 139)) } : nil)
            Button { showingStages = true } label: {
                VStack(spacing:large ? 12 : 5) {
                    timeline(width:width,large:large)
                    let start = max(0,min(position.index-1,program.stages.count-3))
                    HStack(spacing:large ? 8 : 5) {
                        ForEach(start..<min(start+3,program.stages.count),id:\.self) { index in
                            stagePreview(index,large:large)
                        }
                    }.fixedSize(horizontal:false,vertical:true)
                    if showAll {
                        HStack {
                            Label(stagesTitle,systemImage:"list.bullet")
                            Spacer()
                            Image(systemName:"chevron.right").font(.caption.bold())
                        }.padding(.horizontal,12).frame(minHeight:44)
                            .overlay(RoundedRectangle(cornerRadius:10).stroke(Color(uiColor:.separator),lineWidth:0.5))
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(stagesTitle)
                .accessibilityValue(Text(label("stage_format",position.index+1,program.stages.count)+" · "+Stage.name(stage.kind)))
                .accessibilityIdentifier("stage-overview")
        }
    }

    private func timeline(width:CGFloat,large:Bool) -> some View {
        let count = program.stages.count
        let stride = max(1,Int(ceil(CGFloat(count)*22/width)))
        return HStack(spacing:count > 40 ? 0 : 2) {
            ForEach(0..<count,id:\.self) { index in
                VStack(spacing:2) {
                    Rectangle().fill(index < position.index ? Color.accentColor : Color.secondary.opacity(0.20))
                        .overlay(alignment:.leading) {
                            if index == position.index {
                                GeometryReader { area in
                                    Rectangle().fill(Color.accentColor.opacity(0.50))
                                        .overlay(alignment:.leading) {
                                            Rectangle().fill(Color.accentColor).frame(width:area.size.width*w.progress)
                                        }
                                }
                            }
                        }.frame(height:large ? 12 : 7)
                    if count <= 40 {
                        Text(index == position.index || (index+1)%stride == 0 ? String(index+1) : "")
                            .font(.caption2).lineLimit(1).minimumScaleFactor(0.5)
                            .foregroundStyle(index == position.index ? .primary : .secondary)
                    }
                }.frame(maxWidth:.infinity)
            }
        }.accessibilityHidden(true)
    }

    private func stagePreview(_ index:Int,large:Bool) -> some View {
        let step = program.stages[index]
        let current = index == position.index
        let duration = step.condition == "TIME" ? recordDuration(Int(step.target*1000)) : step.description
        let outline = RoundedRectangle(cornerRadius:8)
        return VStack(alignment:.leading,spacing:large ? 6 : 2) {
            if large {
                Text(label(current ? "stage_now" : index < position.index ? "stage_previous" : "stage_next"))
                    .font(.subheadline).foregroundStyle(current ? Color.accentColor : .secondary)
            }
            HStack(spacing:large ? 9 : 6) {
                if large || compact {
                    Text(String(index+1)).font(large ? .title.bold() : .headline)
                    Text(duration).monospacedDigit().font(large ? .headline : .caption.bold())
                } else {
                    VStack(alignment:.leading,spacing:0) {
                        Text(String(index+1)).font(.headline)
                        Text(duration).font(.subheadline.weight(.medium)).monospacedDigit()
                    }
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.caption2)
            }.lineLimit(1).minimumScaleFactor(0.55)
            Text(target(step)).font(large ? .subheadline : .caption).foregroundStyle(.secondary)
                .lineLimit(2).minimumScaleFactor(0.7)
        }.padding(large ? 10 : 6)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            .background(current ? Color.accentColor.opacity(0.08) : .clear,in:outline)
            .overlay(outline.stroke(current ? Color.accentColor.opacity(0.60) : Color.secondary.opacity(0.22)))
    }

    private var mute:some View {
        Button(label(model.hints.muted ? "hint_unmute" : "hint_mute")) { model.toggleHints(for:w.id) }
            .accessibilityIdentifier("mute-hints")
    }
    private var stageList:some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(program.stages.enumerated()),id:\.element.id) { i,step in
                        let selected = i == position.index
                        let frequency = step.frequency.resolved(program.frequency)
                        let heart = step.heart.resolved(program.heart)
                        let unit = w.machine == "ROWER" || w.machine == "TREADMILL" ? "spm" : "rpm"
                        VStack(alignment:.leading,spacing:6) {
                            if selected {
                                Label(label("stage_now"),systemImage:"play.circle.fill").foregroundStyle(Color.accentColor)
                            } else {
                                Text(label(i < position.index ? "stage_previous" : "stage_next")).foregroundStyle(.secondary)
                            }
                            Text("\(i+1) · "+Stage.name(step.kind)+" · "+step.description).font(.headline)
                            Text(target(step))
                            if frequency.enabled && target(step) != frequency.text(unit) { Text(frequency.text(unit)) }
                            if heart.enabled { Text(heart.text("bpm")) }
                        }.padding(.vertical,4).accessibilityElement(children:.combine)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .listRowBackground(selected ? Color.accentColor.opacity(0.12) : Color(uiColor:.secondarySystemGroupedBackground))
                            .id(step.id)
                    }
                }.onAppear { if let id = w.currentStage?.id { proxy.scrollTo(id,anchor:.center) } }
            }
            .safeAreaInset(edge:.bottom) {
                if program.stages.contains(where:{
                    $0.frequency.resolved(program.frequency).enabled || $0.heart.resolved(program.heart).enabled
                }) {
                    mute.buttonStyle(.bordered).padding().frame(maxWidth:.infinity).background(.bar)
                }
            }.navigationTitle(label("stage_overview")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.confirmationAction) {
                        Button(label("close")) { showingStages = false }.accessibilityIdentifier("close-stages")
                    }
                }
        }
    }
    private func target(_ stage:Stage) -> String {
        if let percent = stage.percent {
            if let level = model.level(for:percent) { return label("stage_level",number(level),model.scale?.percent(level) ?? percent) }
            return label("stage_target",percent)
        }
        if let speed = stage.speed {
            let s = number(speed*(miles ? 2.236936 : 3.6))+(miles ? " mph" : " km/h")
            return s+(stage.incline.map { " · "+number($0)+"%" } ?? "")
        }
        if let incline = stage.incline { return label("incline")+" · "+number(incline)+"%" }
        let f = stage.frequency.resolved(program.frequency)
        return f.enabled ? f.text(w.machine == "ROWER" || w.machine == "TREADMILL" ? "spm" : "rpm") : Stage.name(stage.kind)
    }
    private func range(_ title:String,_ bounds:Bounds,_ unit:String,_ state:RangeMonitor.Position) -> some View {
        Text(title+" · "+bounds.text(unit)+(state == .unavailable ? "" : " · "+label(state.rawValue)))
            .foregroundStyle(state == .below || state == .above ? Color.orange : Color.primary)
    }
}
