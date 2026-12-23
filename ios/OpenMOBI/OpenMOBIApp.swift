import SwiftUI
import Charts
import UniformTypeIdentifiers

@main
struct OpenMOBIApp: App {
    @StateObject private var model = TrainingModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup { RootView().environmentObject(model) }
            .onChange(of:phase) { model.sceneChanged($0) }
    }
}

// Associate each SwiftUI root with its existing UIKit session for PiP restoration.
private struct WindowReader: UIViewRepresentable {
    let connected:(UIWindowScene) -> Void

    final class Reader: UIView {
        var report:((UIWindowScene) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self,let scene = self.window?.windowScene else { return }
                self.report?(scene)
            }
        }
    }
    func makeUIView(context:Context) -> Reader {
        let view = Reader()
        view.isUserInteractionEnabled = false
        view.report = connected
        return view
    }
    func updateUIView(_ view:Reader,context:Context) { view.report = connected }
}

// ScenePhase can lag during AVKit's hand-off to a second window. Check the
// destination view itself, including when it was already on the navigation stack.
private struct WorkoutVisibility:UIViewRepresentable {
    let visible:(UIWindowScene) -> Void

    final class Probe:UIView {
        var report:((UIWindowScene) -> Void)?
        private var scheduled = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            check()
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            check()
        }
        @objc func sceneActivated(_ note:Notification) { check() }
        func check() {
            guard !scheduled,window != nil else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard let window = self.window,let scene = window.windowScene,
                      scene.activationState == .foregroundActive ||
                      (scene.activationState == .foregroundInactive && window.isKeyWindow),
                      !self.bounds.isEmpty,self.convert(self.bounds,to:window).intersects(window.bounds) else { return }
                var parent:UIView? = self
                while let view = parent {
                    guard !view.isHidden,view.alpha > 0 else { return }
                    parent = view.superview
                }
                self.report?(scene)
            }
        }
    }
    func makeUIView(context:Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        NotificationCenter.default.addObserver(view,selector:#selector(Probe.sceneActivated(_:)),name:UIScene.didActivateNotification,object:nil)
        return view
    }
    func updateUIView(_ view:Probe,context:Context) {
        view.report = visible
        view.check()
    }
    static func dismantleUIView(_ view:Probe,coordinator:()) {
        NotificationCenter.default.removeObserver(view)
        view.report = nil
    }
}

// Leaving a workout switches tabs. A navigation pop would first reveal the
// workout library, even when the destination is Devices or History.
private struct WorkoutBackGesture: UIViewRepresentable {
    let action: () -> Void

    final class Edge: UIView, UIGestureRecognizerDelegate {
        var back: (() -> Void)?
        private lazy var pan: UIScreenEdgePanGestureRecognizer = {
            let gesture = UIScreenEdgePanGestureRecognizer(target:self,action:#selector(handle(_:)))
            gesture.edges = .left
            gesture.delegate = self
            return gesture
        }()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            pan.view?.removeGestureRecognizer(pan)
            window?.addGestureRecognizer(pan)
        }
        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
            guard let window,window.isKeyWindow,window.rootViewController?.presentedViewController == nil,
                  bounds.contains(pan.location(in:self)) else { return false }
            let speed = pan.velocity(in:self)
            return speed.x > abs(speed.y)
        }
        @objc private func handle(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard gesture.state == .ended else { return }
            let drag = gesture.translation(in:self)
            guard drag.x > abs(drag.y),
                  drag.x > min(120,bounds.width * 0.3) || (drag.x > 32 && gesture.velocity(in:self).x > 600) else { return }
            back?()
        }
        func detach() {
            pan.view?.removeGestureRecognizer(pan)
            back = nil
        }
    }
    func makeUIView(context:Context) -> Edge {
        let edge = Edge()
        edge.isUserInteractionEnabled = false
        return edge
    }
    func updateUIView(_ view:Edge,context:Context) { view.back = action }
    static func dismantleUIView(_ view:Edge,coordinator:()) { view.detach() }
}

struct RootView: View {
    @EnvironmentObject var model: TrainingModel
    @Environment(\.dynamicTypeSize) private var type
    @State private var window = UUID()
    @State private var tab = 0
    @State private var filter = RecordFilter()
    @State private var historyRecord: UUID?
    @State private var devicePath = NavigationPath()
    @State private var settingsPath = NavigationPath()
    private func devices() { devicePath = NavigationPath(); tab = 2 }
    private func returnToTraining() {
        if tab != 0 { tab = 0 }
        if !model.showTraining { model.showTraining = true }
    }
    private func leaveTraining() {
        guard owns,tab == 0,model.inUse,model.review == nil,model.selection == nil else { return }
        tab = model.recorder?.workout.staged == true ? 1 : 2
    }
    private func openToday() {
        filter = RecordFilter(owner:model.current?.id ?? "current",day:Date(),all:true,year:0)
        historyRecord = nil
        tab = 1
    }
    private var picker: Binding<SelectionRequest?> {
        Binding(get:{ owns && model.selection?.window == window ? model.selection : nil },
                set:{ if $0 == nil && owns { model.selection = nil } })
    }
    private var owns: Bool { model.owner == window }
    @Environment(\.scenePhase) private var scenePhase
    private var visibleWorkout: Bool { tab == 0 && model.inUse && scenePhase == .active }

    private var unavailable: some View {
        ScrollView {
            VStack(spacing:20) {
                Image("Wordmark").resizable().scaledToFit().frame(width:64,height:64)
                    .clipShape(RoundedRectangle(cornerRadius:14)).accessibilityHidden(true)
                Text("OpenMOBI").font(.title.bold())
                Label("storageError",systemImage:"exclamationmark.triangle")
                    .fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("store-unavailable")
                Button(action:model.retryStorage) {
                    Label("storageRetry",systemImage:"arrow.clockwise").frame(minHeight:44)
                }.buttonStyle(.borderedProminent).disabled(!owns).accessibilityIdentifier("retry-store")
            }.frame(maxWidth:440).padding(24).frame(maxWidth:.infinity)
        }
    }

    private var tabs: some View {
        TabView(selection:$tab) {
            NavigationStack {
                TrainingHome(connect:devices,today:openToday) {
                    Dashboard(window:window,selected:tab == 0,connect:devices,back:leaveTraining)
                }
                .toolbar(model.inUse && tab == 0 ? .hidden : .automatic,for:.tabBar)
            }.tabItem { Label(label("train"),systemImage:"play.fill") }.tag(0)
            HistoryView(filter:$filter,recordID:$historyRecord)
                .tabItem { Label(label("history"),systemImage:"list.bullet") }.tag(1)
            NavigationStack(path:$devicePath) {
                Devices(demoHistory:{ range in
                    filter = RecordFilter(owner:"all",source:2,requestedRange:range,all:true,year:0)
                    historyRecord = nil
                    tab = 1
                }) { tab = 0; if model.inUse { returnToTraining() } }.brandToolbar()
            }.tabItem { Label(label("devices"),systemImage:"magnifyingglass") }.tag(2)
            NavigationStack(path:$settingsPath) {
                SettingsView(window:window).brandToolbar()
            }.tabItem { Label(label("settings"),systemImage:"gearshape") }.tag(3)
        }.disabled(!owns)
    }

    var body: some View {
        VStack(spacing:0) {
            if model.demo && (!model.inUse || tab != 0 || type.isAccessibilitySize) {
                Label(loc(type.isAccessibilitySize ? "demoShort" : "demo"),systemImage:"testtube.2").font(.headline)
                    .accessibilityLabel(Text("demo"))
                    // Leave room for iPad window controls, while keeping the label
                    // on the leading side of a phone's display division.
                    .frame(maxWidth:.infinity,alignment:UIDevice.current.userInterfaceIdiom == .pad ? .center : .leading)
                    .padding(.horizontal,UIDevice.current.userInterfaceIdiom == .pad ? 68 : 16)
                    .padding(.vertical,8).background(.yellow).foregroundStyle(.black)
            }
            if !owns {
                Button("takeover") { model.claim(window) }.frame(minHeight:44)
                    .accessibilityIdentifier("takeover")
            }
            #if DEBUG && targetEnvironment(simulator)
            if owns && ProcessInfo.processInfo.arguments.contains("-twoWindows") {
                HStack {
                    Button("New training window",action:model.createTestWindow).accessibilityIdentifier("new-window")
                    if model.createdWindow == window {
                        Button("Close test window") { model.closeTestWindow(window) }
                            .accessibilityIdentifier("close-test-window")
                    }
                }
            }
            #endif
            if model.inUse && tab != 0 {
                Button(action:returnToTraining) {
                    WorkoutBanner(active:model.recorder,machine:model.machine)
                        .id(model.library.language)
                }.disabled(!owns).accessibilityIdentifier("return-workout")
            }
            if model.store == nil { unavailable }
            else { tabs }
        }
        .environment(\.locale,model.locale)
        .preferredColorScheme(model.theme)
        .sheet(item:picker) { request in ProfilePicker(request:request) }
        .sheet(item:Binding(get:{ owns ? model.result : nil },set:{ if owns { model.result = $0 } })) { workout in
            Detail(workout:workout,justSaved:true,closePane:{ if owns { model.result = nil } })
        }
        .onChange(of:model.showTraining) { if $0 && owns { tab = 0 } }
        // SwiftUI resets an alert's presentation binding while updating the
        // view. Publish the dismissal once, after that update and only if
        // another notice or a change of owner hasn't superseded this one.
        .alert(model.notice.map { label($0) } ?? "",isPresented:Binding(get:{ owns && model.notice != nil },
                set:{ shown in
                    guard !shown,owns,let notice = model.notice else { return }
                    DispatchQueue.main.async {
                        if owns && model.notice == notice { model.notice = nil }
                    }
                })) { Button("ok") {} }
        .background(WindowReader { model.connect(window,scene:$0) })
        .onReceive(NotificationCenter.default.publisher(for:UIScene.didDisconnectNotification)) { note in
            if let scene = note.object as? UIWindowScene { model.disconnected(window,scene:scene) }
        }
        .onAppear { model.register(window) }
        .onChange(of:visibleWorkout) { model.setDashboardVisible($0,in:window) }
        .onAppear { model.setDashboardVisible(visibleWorkout,in:window) }
        .onDisappear { model.setDashboardVisible(false,in:window) }
        .onDisappear { model.release(window) }
        .onChange(of:model.owner) { next in
            if next == window && model.inUse { returnToTraining() }
        }
        .onChange(of:model.deviceRoute) { _ in if owns { devices() } }
        .onChange(of: model.restoreWindow) { requested in
            guard requested == window else { return }
            var transaction = Transaction(animation:nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { returnToTraining() }
        }

        .alert("storageError",isPresented:Binding(get:{ owns && model.storageError },
            set:{ shown in
                guard !shown,owns else { return }
                DispatchQueue.main.async { if owns && model.storageError { model.storageError = false } }
            })) { Button("ok",role:.cancel) {} }
    }
}

private struct WorkoutBanner:View {
    let active:Recorder?
    let machine:String
    private var equipment:String {
        let name = machineName(active?.workout.machine ?? machine)
        guard let w = active?.workout,let program = w.program,let stage = w.position else { return name }
        return name + " · " + label("stage_format",min(stage.index+1,program.stages.count),program.stages.count)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:3) {
            HStack {
                Image(systemName:"figure.run")
                if let active {
                    Text(elapsed(active.workout.elapsed)).monospacedDigit().bold()
                        .lineLimit(1).minimumScaleFactor(0.65).layoutPriority(1)
                    Spacer(minLength:4)
                    Text(label(active.running ? "active" : "paused")).font(.subheadline)
                } else {
                    Text(label("control_only")).bold()
                    Spacer()
                }
                Image(systemName:"chevron.right").font(.caption.bold())
            }
            HStack {
                Text(equipment).foregroundStyle(.secondary)
                Spacer(minLength:6)
                Text(label(active == nil ? "open_app" : "return_workout"))
            }.font(.caption)
        }.padding(.horizontal).padding(.vertical,6).frame(minHeight:44)
            .background(Color.accentColor.opacity(0.10))
            .accessibilityElement(children:.combine)
    }
}

private struct BrandToolbar: ViewModifier {
    @EnvironmentObject var model: TrainingModel
    @Environment(\.dynamicTypeSize) private var size
    private var userItem: some ToolbarContent {
        ToolbarItem(placement:.navigationBarTrailing) {
            Button(action:model.chooseUser) {
                HStack(spacing:6) {
                    Avatar(person:model.current,size:28)
                    if !size.isAccessibilitySize {
                        Text(model.current?.name ?? label("user_select")).font(.subheadline).lineLimit(1)
                            .frame(maxWidth:122)
                    }
                    Image(systemName:model.identityLocked ? "lock.fill" : "chevron.down").font(.caption)
                }.padding(.horizontal,8)
                    .frame(minWidth:44,minHeight:44)
                    .background(.thinMaterial,in:Capsule())
                    .contentShape(Rectangle()).fixedSize(horizontal:false,vertical:true)
            }.buttonStyle(.plain).disabled(model.identityLocked)
                .accessibilityLabel(label("user_select") + (model.current.map { " · " + $0.name } ?? ""))
                .accessibilityIdentifier("current-user")
        }
    }
    func body(content:Content) -> some View {
        content.navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.navigationBarLeading) {
                    HStack(spacing:7) {
                        Image("Wordmark").resizable().scaledToFit().frame(width:29,height:29)
                            .clipShape(RoundedRectangle(cornerRadius:7)).accessibilityHidden(true)
                        if !size.isAccessibilitySize { Text("OpenMOBI").font(.headline.bold()) }
                    }.fixedSize().layoutPriority(2).accessibilityElement(children:.combine).accessibilityLabel("OpenMOBI")
                }
                // The shared toolbar capsule constrains its control to 36pt.
                if #available(iOS 26,*) {
                    userItem.sharedBackgroundVisibility(.hidden)
                } else {
                    userItem
                }
            }
    }
}

extension View {
    func brandToolbar() -> some View { modifier(BrandToolbar()) }
}

private struct Dashboard: View {
    @EnvironmentObject var model: TrainingModel
    @Environment(\.dynamicTypeSize) var type
    @Environment(\.verticalSizeClass) private var vertical
    let window: UUID
    let selected:Bool
    @Environment(\.scenePhase) private var scenePhase
    let connect: () -> Void
    let back: () -> Void
    private func restoreControls() {
        guard model.owner == window else {
            finishID = nil
            edit = nil
            editingMetrics = false
            return
        }
        if finishID != model.review { finishID = model.review }
    }

    @State private var finishID: UUID?
    @State private var edit:PresetEdit?
    @State private var firstMetric = 0
    @State private var editingMetrics = false
    @State private var editorVisible = false
    // The controller may request the dashboard while the user edits a value.
    // Keep unsaved input in this window only, until the same editor is reopened.
    @State private var presetDraft:PresetEditor.Suspended?
    @State private var metricDraft:MetricList.Suspended?
    private var active: Recorder? { model.recorder }
    // Keep the same pending confirmation across rotation and window resizing.
    private var showingFinish: Binding<Bool> {
        Binding(get: {
            model.owner == window && finishID != nil && model.review == finishID
        }, set: { showing in
            guard !showing else { return }
            finishID = nil
            // Allow the chosen action to run before clearing its confirmation.
            DispatchQueue.main.async {
                if finishID == nil { model.cancelFinish(in:window) }
            }
        })
    }

    @ViewBuilder private func finishChoices(_ id: UUID) -> some View {
        Button(label(type.isAccessibilitySize ? "save" : "finish_save")) { model.finish(id:id,in:window) }.accessibilityIdentifier("save")
        Button("cancel",role:.cancel) { model.cancelFinish(in:window) }
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width, height = geo.size.height
            let short = (vertical == .compact || height < 400) && width >= 540 && !type.isAccessibilitySize
            let wide = width >= (type.isAccessibilitySize ? 1050 : 740) && width > height
            if let recording = active, recording.workout.waitingForChoice {
                completion(recording,geometry:geo).toolbar { pictureToolbar }
            } else if #available(iOS 27.1, *), let split = divider(geo) {
                divided(at:split).toolbar { pictureToolbar }
            } else if short {
                HStack(alignment:.top,spacing:12) {
                    ScrollView {
                        readings(expanded:false,compact:true)
                        trend()
                    }.clipped()
                    controlPanel.frame(width:max(258,width*0.43))
                }.padding(.horizontal,12).toolbar { pictureToolbar }
            } else {
                VStack(spacing:0) {
                    // Size the instruments against the actual area above the
                    // action bar, including the iPad window shelf inset.
                    GeometryReader { content in
                        if wide {
                            landscape(width:width,height:content.size.height)
                        } else {
                            portrait(width:min(width,740),height:content.size.height)
                                .frame(maxWidth:.infinity)
                        }
                    }
                    Divider()
                    // iPadOS can place the window shelf over the centre action
                    // when the app is reactivated. Keep the dock stationary
                    // above it, including after the system closes PiP.
                    let shelf = UIDevice.current.userInterfaceIdiom == .pad && height > 560
                    controls(width:width).frame(maxWidth:wide ? 1150 : 740)
                        .frame(maxWidth:.infinity)
                        .padding(.bottom,shelf ? 48 : 0)
                        .background(.regularMaterial)
                }
            }
        }
        // A plan can be selected below the fold. Start each workout at the clock.
        .id(active?.workout.id)
        .background {
            if selected,model.owner == window,edit == nil,!editingMetrics,finishID == nil,model.selection == nil {
                WorkoutBackGesture(action:back)
            }
            if selected,model.showTraining,model.restoreWindow == window,model.owner == window,
               !editorVisible,edit == nil,!editingMetrics {
                WorkoutVisibility { scene in model.acknowledgeRestore(window,scene:scene) }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { restoreControls() }
        }
        .onAppear { restoreControls() }
        .onChange(of:model.owner) { _ in restoreControls() }
        .onChange(of: model.displayID) { _ in
            edit = nil
            editingMetrics = false
            metricDraft = nil
            presetDraft = nil
        }

        .background(Color(uiColor:.systemGroupedBackground))
        .navigationTitle(type.isAccessibilitySize ? model.current?.name ?? "OpenMOBI" : "")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityAction(.escape,back)
        .toolbar {
            ToolbarItem(placement:.navigationBarLeading) {
                Button(action:back) {
                    Label(label("back") + " · " + label(active?.workout.staged == true ? "history" : "devices"),systemImage:"chevron.backward")
                        .labelStyle(.iconOnly)
                }.accessibilityIdentifier("leave-workout").keyboardShortcut("[",modifiers:.command)
            }
            if !type.isAccessibilitySize {
                if #available(iOS 26,*) {
                    workoutIdentity.sharedBackgroundVisibility(.hidden)
                } else { workoutIdentity }
            }
            ToolbarItem(placement:.navigationBarTrailing) {
                Button { editingMetrics = true } label: {
                    if type > .xLarge || vertical == .compact {
                        Image(systemName:"slider.horizontal.3")
                    } else {
                        HStack(spacing:5) {
                            Image(systemName:"display")
                            Text(label("configure_display"))
                        }.font(.subheadline.weight(.medium)).fixedSize()
                    }
                }.accessibilityLabel(label("choose_metrics")).accessibilityIdentifier("edit-metrics")
            }
        }
        .sheet(item:$edit,onDismiss:{ editorVisible = false }) { item in
            PresetEditor(edit:item,suspended:$presetDraft).onAppear { editorVisible = true }
        }
        .sheet(isPresented:$editingMetrics,onDismiss:{ editorVisible = false }) {
            NavigationStack {
                MetricList(machine:active?.workout.machine ?? model.machine,scope:"training",
                           window:window,suspended:$metricDraft)
            }.onAppear { editorVisible = true }
        }
        .alert(label(type.isAccessibilitySize ? "finish_compact" : "finish_save"),isPresented:showingFinish,presenting:finishID,actions:finishChoices,
               message:{ _ in Text(label("finish_note")) })
    }

    private var workoutIdentity: some ToolbarContent {
        ToolbarItem(placement:.navigationBarLeading) {
            VStack(alignment:.leading,spacing:1) {
                HStack(spacing:7) {
                    Text("OpenMOBI").font(.system(size:17,weight:.bold))
                    HStack(spacing:2) {
                        ForEach(WorkoutPalette.accents,id:\.self) { hex in
                            Capsule().fill(Color(cgColor:WorkoutPalette.color(hex))).frame(width:4,height:13)
                        }
                    }.rotationEffect(.degrees(16)).accessibilityHidden(true)
                }
                HStack(spacing:4) {
                    if model.demo {
                        Text("demoShort").font(.system(size:11,weight:.bold)).foregroundStyle(.black)
                            .padding(.horizontal,5).padding(.vertical,1)
                            .background(.yellow,in:RoundedRectangle(cornerRadius:4))
                            .accessibilityLabel(Text("demo")).layoutPriority(1)
                    }
                    if let name = active?.workout.startedName ?? model.current?.name,active != nil {
                        Label(name,systemImage:"lock.fill").font(.system(size:11)).foregroundStyle(.secondary)
                            .labelStyle(.titleAndIcon).frame(maxWidth:75,alignment:.leading)
                    }
                }
            }.lineLimit(1).fixedSize().accessibilityElement(children:.combine)
        }
    }

    // Short, divided and completed layouts have no fixed three-button row.
    private var pictureToolbar:some ToolbarContent {
        ToolbarItem(placement:.navigationBarTrailing) {
            PictureAction(display:model.display,window:window,selected:selected,iconOnly:true)
        }
    }

    // An independent scroll area for each column keeps the clock in place
    // while the user adjusts resistance.
    private func landscape(width:CGFloat,height:CGFloat) -> some View {
        let staged = active?.workout.program != nil
        let available = width-48
        let left = (available * (staged ? 1.42/2.42 : 1.35/2.35)).rounded()
        let right = available-left
        let dense = height < 625
        return HStack(alignment:.top,spacing:16) {
            dashboardScroll(options:false,size:CGSize(width:left,height:height)) {
                if staged {
                    progress(width:left,dense:height < 425,height:height-18)
                } else {
                    connectionStrip
                    freeReadings(width:left,spacious:true,dense:dense)
                }
            }.frame(width:left)
            dashboardScroll(options:true,size:CGSize(width:right,height:height)) {
                VStack(spacing:12) {
                    if staged {
                        values(expanded:true,width:right,dense:dense).instrument()
                    }
                    trainingOptions(compact:dense,spacious:true)
                }.frame(minHeight:max(0,height-8),alignment:.top)
                trend(height:min(240,max(140,height*0.24)))
            }.frame(width:right)
        }.padding(.horizontal,16)
    }

    private func portrait(width:CGFloat,height:CGFloat) -> some View {
        let inset:CGFloat = width < 400 ? 10 : 12
        let pane = width-inset*2
        // On phones the regular three-line stage previews fit tall screens.
        // Compact the other rows independently, keeping the clock legible.
        let dense = height < 620 || model.controlOnly
        let phone = width < 600 && !type.isAccessibilitySize
        let alongside = pane >= 690 && height >= 740 && type <= .xLarge
        return dashboardScroll(options:true,size:CGSize(width:pane,height:height)) {
            if type.isAccessibilitySize {
                readings(expanded:false,statusOnly:true)
                options
                values(expanded:false,width:pane).instrument()
            } else if active?.workout.program != nil {
                // The portrait tablet shares its height between all three
                // panels. Use the same progress budget as TrainingScreen.
                let budget = width >= 600 ? max(390, (height - 56) * 0.38) : nil
                progress(width:pane,dense:dense,height:budget)
                values(expanded:width >= 600,width:pane,dense:phone || dense || (alongside && height < 920)).instrument()
                trainingOptions(compact:phone || dense)
            } else {
                connectionStrip
                freeReadings(width:pane,spacious:width >= 600,dense:phone || dense)
                trainingOptions(compact:phone || dense)
            }
            trend()
        }.padding(.horizontal,inset).frame(maxWidth:width)
    }

    private func dashboardScroll<Content:View>(options:Bool,size:CGSize,
                                             @ViewBuilder content:@escaping () -> Content) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:10,content:content)
                    .padding(.top,8).padding(.bottom,12)
            }
            .task(id:size) {
                if options && model.restoreWindow == nil {
                    await revealPendingFeedback(proxy)
                }
            }
            .onChange(of:model.feedback?.target) { target in
                // Leave visible readings in place when a level changes. With
                // no anchor SwiftUI scrolls only enough to reveal the status.
                if options && !model.automatic && target != nil,
                   model.feedback?.phase(at:model.now) != .matched {
                    proxy.scrollTo("targetFeedback")
                }
            }
        }
    }

    @ViewBuilder private func trend(height:CGFloat = 160) -> some View {
        if let r = active {
            VStack(alignment:.leading) {
                Trend(points:r.recent,machine:r.workout.machine,imperial:model.preferences.imperial,height:height)
            }.card()
        }
    }

    @ViewBuilder private func progress(width:CGFloat,dense:Bool,height:CGFloat? = nil) -> some View {
        if let w = active?.workout,let program = w.program,let position = w.position {
            if type.isAccessibilitySize || position.finished != nil {
                readings(expanded:width > 500,statusOnly:true)
            } else {
                VStack(alignment:.leading,spacing:4) {
                    if !model.connected { Label("disconnected",systemImage:"exclamationmark.triangle") }
                    else if !model.receivingMotion { Text("waiting").foregroundStyle(.secondary) }
                    StageCard(w:w,program:program,position:position,compact:dense,instrumentWidth:width,
                              panelHeight:height.map { max(0,$0-(dense ? 20 : 32)) })
                }.padding(width < 500 || dense ? 10 : 16).instrument()
            }
        }
    }

    private var connectionStrip:some View {
        HStack(spacing:8) {
            Image(systemName:machineIcon(active?.workout.machine ?? model.machine))
                .foregroundStyle(.tint).font(.title2).accessibilityHidden(true)
            Text(model.demo ? label("demo") : model.device.isEmpty ? machineName(model.machine) : model.device)
                .font(.subheadline.weight(.medium)).frame(maxWidth:.infinity,alignment:.leading)
            Text(model.connected ? label("connected") : loc("disconnected"))
                .font(.caption.bold()).foregroundStyle(model.connected ? Color.accentColor : .orange)
            Menu {
                Button(label("devices"),action:connect).accessibilityIdentifier("workout-devices")
                if model.controlOnly { Button(label("disconnect_exit"),action:model.exitControl) }
            } label: {
                Image(systemName:"ellipsis.circle").frame(width:44,height:48)
            }.keyboardShortcut("d",modifiers:.command)
                .accessibilityLabel(label("devices")).accessibilityIdentifier("connection")
        }.padding(.leading,12).padding(.trailing,4).instrument()
    }

    private func freeReadings(width:CGFloat,spacious:Bool,dense:Bool) -> some View {
        VStack(alignment:.leading,spacing:0) {
            VStack(alignment:.leading,spacing:dense ? 3 : 6) {
                if let r = active {
                    Text(loc(r.running ? "recording" : "paused")).statusPill()
                    Text(elapsed(r.workout.elapsed))
                        .font(.system(size:spacious ? (width > 550 ? 80 : 48) : (width >= 360 ? 46 : 38),weight:.bold))
                        .monospacedDigit().minimumScaleFactor(0.55).lineLimit(1)
                        .accessibilityIdentifier("elapsed").accessibilityValue(model.displayTestStatus)
                    Text(label("current_record")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(model.levelKey == nil ? loc("monitor") : label("control_only")).statusPill()
                    Text(label("control_only_help")).font(.subheadline).foregroundStyle(.secondary)
                }
                if model.connected && !model.receivingMotion { Text("waiting").foregroundStyle(.secondary) }
            }.padding(.horizontal,12).padding(.vertical,dense ? 6 : 10)
            values(expanded:spacious,width:width,dense:dense)
        }.instrument()
    }

    @ViewBuilder private func completion(_ r:Recorder,geometry geo:GeometryProxy) -> some View {
        // Keep both continuation notices above the tab bar on short phones.
        // Larger text and longer translations can still scroll at full size.
        let compact = geo.size.width < 680 && geo.size.height < 610 && !type.isAccessibilitySize
        let summary = CompletedPlanSummary(recording:r,compact:compact)
        let saving = model.savingCompletion == r.workout.id
        let actions = VStack(alignment:.leading,spacing:compact ? 8 : 14) {
            if !saving && model.failedCompletion == r.workout.id {
                Label(label("plan_save_error"),systemImage:"exclamationmark.triangle")
                    .foregroundStyle(.red).accessibilityIdentifier("completion-error")
            } else { Text(label("plan_choice_help")) }
            Button {
                model.saveCompleted(r.workout.id,in:window)
            } label: {
                Text(label(saving ? "plan_saving" : "plan_view_details")).frame(maxWidth:.infinity,minHeight:44)
            }.buttonStyle(.borderedProminent).disabled(saving || model.review != nil)
                .accessibilityIdentifier("finish-completed")
            Button {
                model.continueManually(r.workout.id,in:window)
            } label: {
                Text(label(model.levelKey == nil ? "plan_continue" : "plan_continue_manual"))
                    .frame(maxWidth:.infinity,minHeight:44)
            }.buttonStyle(.bordered).disabled(!model.canContinueCompleted)
                .accessibilityIdentifier("continue-manual")
            if !saving && !model.canContinueCompleted && model.review == nil {
                Label(label("connection_lost"),systemImage:"exclamationmark.triangle")
                Button("reconnect",action:connect).frame(minHeight:44).accessibilityIdentifier("reconnect")
            }
            Text(label("plan_same_record")).font(.footnote).accessibilityIdentifier("completion-same-record")
            Text(label("plan_pause_equipment")).font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("completion-equipment")
        }
        if #available(iOS 27.1, *), let split = divider(geo) {
            if split.height > split.width {
                HStack(spacing:split.width) {
                    ScrollView { summary.padding() }.frame(width:split.minX)
                    ScrollView { actions.padding() }
                }
            } else {
                VStack(spacing:split.height) {
                    ScrollView { summary.padding() }.frame(height:split.minY)
                    ScrollView { actions.padding() }
                }
            }
        } else {
            let across = geo.size.width >= 680 && !type.isAccessibilitySize
            ScrollView {
                Group {
                    if across {
                        HStack(alignment:.top,spacing:20) {
                            summary.frame(maxWidth:.infinity)
                            Divider()
                            actions.frame(maxWidth:.infinity)
                        }
                        // Size the divider to the taller column before centering
                        // the card in the scroll view's available height.
                        .fixedSize(horizontal:false,vertical:true)
                    } else {
                        VStack(spacing:compact ? 6 : 16) { summary; Divider(); actions }
                    }
                }.card(padding:compact ? 12 : 16)
                    .frame(maxWidth:across ? 950 : 560)
                    .padding(.horizontal,compact ? 12 : 16)
                    .padding(.vertical,compact ? 8 : 16)
                    .frame(maxWidth:.infinity,minHeight:compact ? nil : geo.size.height)
            }
        }
    }

    // The scroll view itself can be replaced when a window crosses the
    // short/regular or hinged layout threshold. Wait for the final layout,
    // then reveal the pending result in its new scroll view only.
    @MainActor private func revealPendingFeedback(_ proxy:ScrollViewProxy,anchor:UnitPoint? = nil) async {
        guard model.feedback != nil else { return }
        do { try await Task.sleep(nanoseconds:180_000_000) } catch { return }
        guard !Task.isCancelled, model.owner == window, !model.automatic,
              let feedback = model.feedback, feedback.phase(at:model.now) != .matched else { return }
        proxy.scrollTo("targetFeedback",anchor:anchor)
    }

    private var controlPanel:some View {
        GeometryReader { area in
            let pin = area.size.height >= 172 && area.size.width >= 250 &&
                (type.isAccessibilitySize || (active != nil && model.connected && type <= .xLarge))
            let compact = pin && area.size.height < 340
            let anchor: UnitPoint = compact ? .bottom : .center
            VStack(spacing:6) {
                if pin && type.isAccessibilitySize { controls(width:nil) }
                else if pin, let r = active {
                    HStack { actions(r) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(compact ? .small : .regular)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing:8) {
                            if !pin { controls(width:nil) }
                            trainingOptions(compact:compact)
                        }
                    }
                    .clipped()
                    .onChange(of:model.feedback?.target) { target in
                        if !model.automatic && target != nil { proxy.scrollTo("targetFeedback",anchor:anchor) }
                    }
                    .task(id:area.size) { await revealPendingFeedback(proxy,anchor:anchor) }
                }
            }
        }
    }

    // Region coordinates are local to the dashboard, including in a resized window.
    @available(iOS 27.1, *)
    private func divider(_ geo: GeometryProxy) -> CGRect? {
        for region in geo.reservedRegions(kind:.division, options:.includeInactive) {
            let rect = region.frame
            if rect.height > rect.width, rect.minX >= 240, geo.size.width - rect.maxX >= 240 { return rect }
            if rect.width > rect.height, rect.minY >= 140, geo.size.height - rect.maxY >= 140 { return rect }
        }
        return nil
    }

    @ViewBuilder private func divided(at rect: CGRect) -> some View {
        let readings = ScrollView {
            VStack(alignment:.leading,spacing:12) {
                metrics
                if let r = active { VStack(alignment:.leading) { Trend(points:r.recent,machine:r.workout.machine,imperial:model.preferences.imperial) }.card() }
            }.padding(12)
        }
        let panel = controlPanel
            .padding(12)
        if rect.height > rect.width {
            HStack(spacing:rect.width) {
                readings.frame(width:rect.minX)
                panel
            }
        } else {
            VStack(spacing:rect.height) {
                readings.frame(height:rect.minY)
                panel
            }
        }
    }

    @ScaledMetric(relativeTo:.largeTitle) private var largeTimer: CGFloat = 54
    private var metrics: some View { readings(expanded:false) }

    private func readings(expanded: Bool, statusOnly: Bool = false,compact:Bool = false) -> some View {
        let paired = compact && model.controlOnly && model.connected && model.levelKey != nil && !type.isAccessibilitySize
        return VStack(alignment:.leading,spacing:compact ? 6 : 14) {
            if paired {
                let title = Text(label("control_only")).font(.headline)
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:8) {
                        connection.fixedSize(horizontal:true,vertical:false)
                        Spacer(minLength:0)
                        title.fixedSize()
                    }
                    VStack(alignment:.leading,spacing:6) { connection; title }
                }
                Text(label("control_only_help")).font(.subheadline).foregroundStyle(.secondary)
            } else if !statusOnly || active == nil || !model.connected {
                connection
            }
            if let r = active {
                let clock = Text(elapsed(r.workout.elapsed))
                    .font(expanded ? .system(size:largeTimer,weight:.bold,design:.rounded) :
                            .system(compact ? .title2 : .largeTitle,design:.rounded).bold())
                    .monospacedDigit().minimumScaleFactor(0.65).lineLimit(1).accessibilityIdentifier("elapsed").accessibilityValue(model.displayTestStatus)
                HStack(alignment:.firstTextBaseline) {
                    Text(loc(r.running ? "recording" : "paused")).font(.headline)
                    if compact {
                        Spacer(minLength:4)
                        clock.layoutPriority(1)
                    } else if !r.workout.staged && !type.isAccessibilitySize {
                        Spacer()
                        Text(label("current_record")).font(.caption).foregroundStyle(.secondary)
                    }
                }.id("trainingClock")
                if !compact { clock }
                if statusOnly && model.connected { connection }
            } else if model.connected && !paired {
                if model.levelKey == nil {
                    Text("monitor").font(.headline)
                } else {
                    VStack(alignment:.leading,spacing:4) {
                        Text(label("control_only")).font(.headline)
                        Text(label("control_only_help")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if model.connected && !model.receivingMotion { Text("waiting").foregroundStyle(.secondary) }
            if let w = active?.workout, let program = w.program, let position = w.position {
                StageCard(w:w,program:program,position:position,compact:compact)
            }
            if !statusOnly && (model.connected || active != nil) { values(expanded:expanded) }
        }.card(padding:compact ? 10 : 16)
    }

    @ViewBuilder private var connection: some View {
        if model.connected {
            let name = model.device.isEmpty ? model.family : model.device
            Button(action:connect) {
                ViewThatFits(in:.horizontal) {
                    Label(name,systemImage:"checkmark.circle.fill").fixedSize()
                    VStack(alignment:.leading,spacing:4) {
                        Image(systemName:"checkmark.circle.fill").accessibilityHidden(true)
                        Text(name).fixedSize(horizontal:false,vertical:true)
                    }
                }.multilineTextAlignment(.leading).frame(minHeight:44)
            }.keyboardShortcut("d",modifiers:.command).accessibilityIdentifier("connection")
        } else if active == nil {
            Label("idle",systemImage:"antenna.radiowaves.left.and.right")
                .font(.title2.bold())
            Text("scanHelp").foregroundStyle(.secondary)
        } else {
            Label("disconnected",systemImage:"exclamationmark.triangle").font(.headline)
        }
    }

    private func values(expanded:Bool,width:CGFloat = 340,dense:Bool = false) -> some View {
        MetricPages(firstMetric:$firstMetric,width:width,expanded:expanded,dense:dense) { editingMetrics = true }
    }

    private var options: some View { trainingOptions(compact:false) }

    @ViewBuilder private func trainingOptions(compact:Bool,spacious:Bool = false) -> some View {
        if active?.workout.stage != nil || model.connected || model.feedback != nil {
            optionCard(compact:compact,spacious:spacious).frame(maxWidth:.infinity)
        }
    }

    private func optionCard(compact:Bool = false,spacious:Bool = false) -> some View {
        VStack(alignment:.leading,spacing:16) {
            if let r = active {
                if r.workout.program == nil, let stage = r.workout.stage {
                    Text(loc(["warm","steady","cool","complete"][stage])).font(.headline)
                    if let target = r.workout.target {
                        Text(loc("target") + " · \(target) rpm")
                    }
                    ProgressView(value:min(Double(r.workout.elapsed)/600000,1))
                }
            }
            if model.levelKey != nil || model.feedback != nil {
                LevelControls(edit:$edit,compact:compact,spacious:spacious)
            } else if model.connected {
                Label("readOnly",systemImage:"eye")
                if ["BIKE","ELLIPTICAL","JUMP_ROPE","DUMBBELL"].contains(model.machine) {
                    ReadOnlyResistance()
                }
                if active?.workout.program == nil && ["ROWER","TREADMILL"].contains(model.machine) {
                    Text(label(model.machine == "ROWER" ? "plan_rower_help" : "plan_treadmill_help"))
                        .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("manual-guidance")
                }
            }
        }.padding(.horizontal,spacious ? 16 : 12).padding(.vertical,compact ? 4 : 8).instrument()
    }

    @ViewBuilder private func pictureAction(width:CGFloat?) -> some View {
        if let width {
            let icon = width < 350 || type.isAccessibilitySize
            PictureAction(display:model.display,window:window,selected:selected,iconOnly:icon)
                .buttonStyle(.bordered)
        }
    }

    @ViewBuilder private func controls(width:CGFloat?) -> some View {
        if type.isAccessibilitySize {
            // Keep commands pinned while scrolling at large text sizes.
            HStack(spacing:8) {
                if let r = active {
                    if !model.connected { reconnectButton }
                    actions(r)
                } else { idleActions }
                pictureAction(width:width)
            }.buttonStyle(.borderedProminent).controlSize(.small).padding(8)
        } else {
            VStack(spacing:8) {
                if active != nil && !model.connected { reconnectButton }
                HStack(spacing:8) {
                    if let r = active { actions(r) } else { idleActions }
                    pictureAction(width:width)
                }
            }.buttonStyle(.borderedProminent)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal,10).padding(.vertical,6)
        }
    }

    @ViewBuilder private func actionTitle(_ title:String,symbol:String,brief:String? = nil) -> some View {
        if type.isAccessibilitySize {
            TrainingActionTitle(title:title,symbol:symbol,brief:brief)
        } else {
            ViewThatFits(in:.horizontal) {
                Label(title,systemImage:symbol).fixedSize()
                if let brief { Label(brief,systemImage:symbol).fixedSize() }
                Text(title).fixedSize()
                if let brief { Text(brief).fixedSize() }
                Text(brief ?? title).lineLimit(1).minimumScaleFactor(0.65)
            }.frame(maxWidth:.infinity,minHeight:44)
                .accessibilityLabel(title)
        }
    }

    private var reconnectButton:some View {
        Button {
            #if DEBUG && targetEnvironment(simulator)
            if model.interrupted { model.reconnectFixture(); return }
            #endif
            connect()
        } label: {
            actionTitle(loc("reconnect"),symbol:"arrow.clockwise")
        }.accessibilityIdentifier("reconnect")
    }

    @ViewBuilder private var idleActions:some View {
        if model.connected {
            Button { model.start() } label: { actionTitle(loc("start"),symbol:"play.fill") }
                .disabled(model.machine == "UNKNOWN").accessibilityIdentifier("start")
        } else {
            Button(action:connect) { actionTitle(loc("connect"),symbol:"magnifyingglass") }
                .accessibilityIdentifier("connect")
        }
        if model.controlOnly {
            Button { model.exitControl() } label: {
                actionTitle(label("exit_control"),symbol:"xmark")
            }.buttonStyle(.bordered).accessibilityLabel(label("disconnect_exit"))
                .accessibilityIdentifier("exit-control")
        }
    }

    @ViewBuilder private func actions(_ r:Recorder) -> some View {
        Button { if r.running { model.pause() } else { model.resume() } } label: {
            actionTitle(loc(r.running ? "pause" : "resume"),symbol:r.running ? "pause.fill" : "play.fill")
                .contentTransition(.identity)
        }.disabled(!model.connected && !r.running).accessibilityIdentifier("pause")
        Button { model.askFinish(in:window); finishID = r.workout.id } label: {
            actionTitle(label("finish_save"),symbol:"stop.fill",brief:label("finish_compact"))
        }.buttonStyle(.bordered).tint(.red).accessibilityIdentifier("finish")
    }
}

// Give the workout and the AVKit frame the same ink, secondary text and
// borders. Increased Contrast continues to use the system's stronger labels.
private struct InstrumentSurface:ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content:Content) -> some View {
        let palette = WorkoutPalette(dark:scheme == .dark)
        let high = contrast == .increased
        let outline = RoundedRectangle(cornerRadius:14)
        content.frame(maxWidth:.infinity,alignment:.leading)
            .foregroundStyle(high ? Color.primary : Color(cgColor:palette.ink),
                              high ? Color.secondary : Color(cgColor:palette.muted))
            .background(high ? Color(uiColor:.secondarySystemGroupedBackground) : Color(cgColor:palette.surface),in:outline)
            .overlay(outline.stroke(high ? Color.secondary : Color(cgColor:palette.line)))
    }
}

private extension View {
    func instrument() -> some View { modifier(InstrumentSurface()) }

    func statusPill() -> some View {
        font(.subheadline.bold()).foregroundStyle(Color.accentColor)
            .padding(.horizontal,10).padding(.vertical,4)
            .background(Color.accentColor.opacity(0.09),in:Capsule())
    }

    func card(padding inset:CGFloat = 16) -> some View {
        padding(inset).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:22))
    }
}

private struct Trend: View {
    let points: [Point]
    let machine:String
    let imperial:Bool
    var height: CGFloat = 160
    private var metric: SeriesMetric {
        switch machine {
        case "JUMP_ROPE": return .cadence
        case "DUMBBELL": return .load
        default: return .power
        }
    }
    private var title:String {
        let estimated = metric == .power && points.contains { $0.value.estimated && $0.value.watts != nil }
        return (estimated ? loc("estimatedPower") : metric.title(machine)) + " · " + metric.unit(machine,imperial:imperial)
    }
    private struct Mark: Identifiable {
        let id: Int
        let segment: Int
        let value: Double
    }
    private var marks: [Mark] {
        var last = -10000, group = 0
        return points.compactMap { point in
            guard let raw = metric.value(point.value), raw.isFinite else { return nil }
            let value = metric.convert(raw,imperial:imperial)
            if point.id - last > 1750 { group += 1 }
            last = point.id
            return Mark(id:point.id,segment:group,value:value)
        }
    }
    var body: some View {
        Text(title).font(.headline).accessibilityIdentifier("live-series")
        let series = marks
        if series.isEmpty { Text("waiting").foregroundStyle(.secondary) }
        else if let first = points.first, let last = points.last {
            // Keep the actual time gaps, without reserving space for evicted samples.
            let start = Double(first.id) / 1000
            let end = max(start + 1, Double(last.id) / 1000)
            Chart(series) { m in
                LineMark(x:.value("s",Double(m.id)/1000),y:.value(title,m.value),series:.value("Group",m.segment))
                    .symbol(.circle).symbolSize(series.count == 1 ? 20 : 0)
            }
            .chartXScale(domain:start...end)
            .frame(height:height).chartXAxisLabel("s")
        }
    }
}

struct CSV: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText,.plainText] }
    let data: Data
    init(_ text: String) { data = Data(text.utf8) }
    init(configuration:ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:data) }
}

struct Records: View {
    @EnvironmentObject var model: TrainingModel
    @StateObject private var transfer = TransferModel()
    @AppStorage("retention",store:Records.retentionStore) private var days = 0
    private static let retentionStore:UserDefaults? = {
        #if DEBUG && targetEnvironment(simulator)
        if let name = ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"],let id = UUID(uuidString:name) {
            return UserDefaults(suiteName:"OpenMOBI.Retention."+id.uuidString)
        }
        #endif
        return nil
    }()
    let window: UUID
    @State private var preview = false
    @State private var pruning:Set<UUID>?
    @State private var cutoff = Date.distantPast
    private var affected: [Workout] {
        model.records.filter { $0.end.map { $0 < cutoff } == true }
    }
    var body: some View {
        List {
            BackupSection(transfer:transfer)
            Section {
                Picker("retention",selection:$days) {
                    Text("keep").tag(0)
                    ForEach([30,90,365],id:\.self) { Text("\($0) " + loc("days")).tag($0) }
                }.accessibilityIdentifier("retention")
                if days > 0 {
                    Button("reviewCleanup") {
                        cutoff = Date().addingTimeInterval(-Double(days)*86400)
                        preview = true
                    }.disabled(!model.canModifyRecords).frame(minHeight:44).accessibilityIdentifier("cleanup-preview")
                }
            } footer: { Text("localOnly") }
        }.navigationTitle(label("data_management"))
        .modifier(TransferPresentation(transfer:transfer))
        .sheet(isPresented:$preview) {
            NavigationStack {
                List {
                    Section {
                        LabeledContent("beforeDate",value:cutoff.formatted())
                        LabeledContent("affected",value:String(affected.count)).accessibilityIdentifier("cleanup-count")
                        Text("backupFirst").foregroundStyle(.secondary)
                    }
                    ForEach(affected) { workout in
                        NavigationLink {
                            Detail(workout:workout)
                        } label: {
                            Text(workout.start.formatted() + " · " + workout.device)
                                .frame(minHeight:44)
                        }
                    }
                    if !affected.isEmpty {
                        Button("prune",role:.destructive) { pruning = Set(affected.map(\.id)) }
                            .frame(minHeight:44).disabled(!model.canModifyRecords).accessibilityIdentifier("cleanup-prune")
                            .alert("prune",isPresented:Binding(get:{ pruning != nil },set:{ if !$0 { pruning = nil } }),
                                   presenting:pruning) { ids in
                                Button("prune",role:.destructive) {
                                    model.prune(before:cutoff,confirmed:ids,window:window)
                                    preview = false
                                }.accessibilityIdentifier("cleanup-confirm")
                                Button("cancel",role:.cancel) {}
                            } message: { ids in
                                Text(loc("affected")+" · "+String(ids.count)+"\n"+loc("beforeDate")+" · "+cutoff.formatted())
                            }
                    }
                }
                .navigationTitle("reviewCleanup")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("cancel") { preview = false }.accessibilityIdentifier("cleanup-cancel") }
            }.onChange(of:model.owner) { if $0 != window { preview = false } }
        }
    }
}

