import SwiftUI
import AVFoundation
import OpenProtocol

// Scene identifiers belong to the UI. Neither a second view nor a transfer of
// ownership should replace the recorder or close a pending confirmation.
struct TrainingWindows {
    private(set) var owner:UUID?
    private var open = [UUID]()
    mutating func register(_ window:UUID) {
        guard !open.contains(window) else { return }
        open.append(window)
        if owner == nil { owner = window }
    }
    mutating func claim(_ window:UUID) {
        guard open.contains(window) else { return }
        owner = window
    }
    mutating func remove(_ window:UUID) {
        open.removeAll { $0 == window }
        if owner == window { owner = open.last }
    }
}

@MainActor
final class TrainingModel: ObservableObject {
    @Published var library = UserLibrary()
    @Published var selection: SelectionRequest?
    @Published var notice: String?
    @Published var managingData = false
    @Published private(set) var pendingStart: PendingProgramStart?
    var busy: Bool { managingData || pendingStart != nil }
    // A report reads completed records on a separate connection. Prevent
    // changes to those records without suspending the current workout.
    @Published var readingRecords = false
    @Published var controlOnly = false
    @Published var showTraining = false
    @Published var result: Workout?
    @Published var demoMachine = "ELLIPTICAL"
    var startupConfirmed = false
    var applyingPreferences = false
    let radio = Radio()
    let display = PictureInPictureCoordinator()
    let notifications = TrainingNotifications()
    private var background = false
    @Published private(set) var deviceRoute:UUID?
    func sceneChanged(_ phase:ScenePhase) {
        if phase == .inactive { return }
        if background != (phase == .background) {
            radio.event(phase == .background ? "background" : "foreground",
                        endpoint:"powerSave=\(ProcessInfo.processInfo.isLowPowerModeEnabled)")
        }
        background = phase == .background
        if background { cancelQueuedLevel() }
        if !background { notifications.refresh() }
        statusNotice()
    }
    private func statusNotice() {
        if !background, notice == nil, let link = equipment, link.syncInterrupted {
            link.acknowledgeSyncGap()
            notice = "setpointInterrupted"
        }
        guard background, inUse || (!demo && !radio.links.isEmpty) else {
            notifications.show(nil)
            return
        }
        notifications.show(TrainingNotice(session:inUse ? displayID : nil,running:recorder?.running == true,
            connected:connected || (!inUse && radio.links[true]?.ready == true),
            completed:recorder?.workout.waitingForChoice == true,elapsedMs:recorder?.workout.elapsed,demo:demo,
            interrupted:equipment?.syncInterrupted == true))
    }
    @Published var displayOptions = DisplayOptions() {
        didSet {
            let type = recorder?.workout.machine ?? machine
            if !applyingPreferences && oldValue != displayOptions && machines.contains(type) {
                updateLibrary { $0.preferences.displays[type] = displayOptions }
            }
            updateDisplay()
        }
    }
    @Published private(set) var restoreWindow: UUID?
    var monitoringID = UUID()
    var displayID: UUID { recorder?.workout.id ?? monitoringID }

    var displayTestStatus: String {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-pipTrace") {
            return " id=\(displayID) running=\(recorder?.running == true) point=\(recorder?.recent.last?.id ?? 0) writes=\(testCommands)"
        }
        #endif
        return ""
    }

    func updateDisplay() {
        guard display.needsUpdates, display.session == displayID else { return }
        display.present(.make(id: displayID, now: now, date: Date(), recorder: recorder, live: live,
                              machine: recorder?.workout.machine ?? machine, connected: connected, demo: demo, reviewing: review != nil,
                              feedback: feedback, options: displayOptions,
                              settings:preferences, family:recorder?.workout.family ?? family, scale:scale,
                              automatic:automatic,reportsLevel:demo || equipment?.decoder?.feedbackExpected != false,
                              dark:theme.map { $0 == .dark } ?? display.darkInterface,commanded:equipment?.commanded,
                              localize:loc))
    }

    func acknowledgeRestore(_ window:UUID,scene:UIWindowScene) {
        guard owner == window,restoreWindow == window,showTraining,inUse,
              sessions[window] == scene.session.persistentIdentifier else { return }
        display.trace("dashboardVisible")
        restoreWindow = nil
        display.restored(session: displayID)
    }

    @Published private(set) var demo = false
    @Published var live: Reading?
    @Published private(set) var recorder: Recorder?
    @Published private(set) var records = [Workout]()
    @Published private var issuedLevel:Feedback?
    @Published private var manualLevels = ManualLevels()
    var feedback:Feedback? { manualLevels.pending?.feedback ?? issuedLevel }
    private var levelRequest = 0
    func diagnostics() throws -> String {
        try radio.report(demo:demo,model:UIDevice.current.model,feedback:feedback,
                         request:issuedLevel == nil ? nil : levelRequest,revision:revision)
    }
    @Published private var windows = TrainingWindows()
    // Retain no UIScene or UIWindow. Only request an existing matching session.
    private var sessions = [UUID:String]()
    #if DEBUG && targetEnvironment(simulator)
    private var existingScenes:Set<String>?
    @Published private(set) var createdWindow:UUID?
    private var testWindows:Bool {
        let p = ProcessInfo.processInfo
        return p.environment["OPENMOBI_TEST_STORE"].flatMap(UUID.init(uuidString:)) != nil && p.arguments.contains("-twoWindows")
    }
    func createTestWindow() {
        guard testWindows,existingScenes == nil else { return }
        existingScenes = Set(UIApplication.shared.openSessions.map(\.persistentIdentifier))
        UIApplication.shared.requestSceneSessionActivation(nil,userActivity:nil,options:nil) { error in
            print("Scene activation failed",error.localizedDescription)
        }
    }
    func closeTestWindow(_ window:UUID) {
        guard testWindows,createdWindow == window,let key = sessions[window],
              existingScenes?.contains(key) == false, sessions.count > 1,
              let target = UIApplication.shared.openSessions.first(where:{ $0.persistentIdentifier == key }) else { return }
        UIApplication.shared.requestSceneSessionDestruction(target,options:nil) { error in
            print("Scene closure failed",error.localizedDescription)
        }
    }
    #endif
    func connect(_ window:UUID, scene:UIWindowScene) {
        let key = scene.session.persistentIdentifier
        // A disconnected scene can reconnect without recreating its SwiftUI root.
        if sessions[window] == nil { register(window) }
        sessions[window] = key
        #if DEBUG && targetEnvironment(simulator)
        if testWindows,createdWindow == nil,existingScenes?.contains(key) == false { createdWindow = window }
        #endif
    }

    // The idle timer is process-wide. A secondary scene disappearing must
    // not dim a dashboard that is still visible in another active scene.
    private var visibleDashboards = Set<UUID>()
    func setDashboardVisible(_ visible:Bool,in window:UUID) {
        let wasEmpty = visibleDashboards.isEmpty
        if visible { visibleDashboards.insert(window) } else { visibleDashboards.remove(window) }
        if visibleDashboards.isEmpty != wasEmpty {
            UIApplication.shared.isIdleTimerDisabled = !visibleDashboards.isEmpty
        }
    }

    func disconnected(_ window:UUID,scene:UIWindowScene) {
        if sessions[window] == scene.session.persistentIdentifier { release(window) }
    }

    private func route(to window:UUID?) {
        restoreWindow = window
        display.trace("route scenes=\(sessions.count) owner=\(owner == window)")
        guard let window,let key = sessions[window],
              let target = UIApplication.shared.connectedScenes.first(where:{ $0.session.persistentIdentifier == key }),
              target.activationState == .background,
              sessions.count > 1 || display.origin != window else { return }
        UIApplication.shared.requestSceneSessionActivation(target.session,userActivity:nil,options:nil)
    }
    var owner:UUID? { windows.owner }
    @Published var storageError = false
    @Published var staged = false
    @Published private(set) var review: UUID?
    @Published private(set) var savingCompletion: UUID?
    @Published private(set) var failedCompletion: UUID?
    @Published private(set) var now = ProcessInfo.processInfo.systemUptime
    @Published private(set) var store: History?
    private var timer: Timer?
    #if DEBUG
    private var simulated = DemoTelemetry()
    #endif
    private var controller = StageController()
    private var revision = 0
    @Published private(set) var automatic = false
    @Published var hints = WorkoutHints()
    private lazy var speaker = AVSpeechSynthesizer()
    #if DEBUG && targetEnvironment(simulator)
    private var replay = AppleDecoder(name:"MB-EP", discovered:"ffe0")
    private var smallFixture:SmallEquipmentFixture?
    private let counterFixture = CounterFixture()
    private var replayEnabled:Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-mbepFixture") || args.contains("-delayedFeedback") || replayFaults
    }
    #endif
    private var feedbackDelay: TimeInterval = 7
    private var demoLevel = 1
    private var demoSent: TimeInterval?
    private var demoStart = 0.0
    #if DEBUG && targetEnvironment(simulator)
    private var testCommands = 0
    private var failOneSave = ProcessInfo.processInfo.arguments.contains("-failOneSave") &&
        UUID(uuidString:ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"] ?? "") != nil
    private let replayFaults = ProcessInfo.processInfo.arguments.contains("-faultFixture")
    private var attempt = 0
    @Published private(set) var interrupted = false
    func reconnectFixture() {
        guard demo, replayFaults, interrupted else { return }
        interrupted = false
        tick()
    }
    #endif
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var equipment: Link? { radio.links[false] }
    var receivingMotion:Bool { demo ? live != nil : equipment?.receivingMotion == true }
    var connected: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if demo && interrupted { return false }
        #endif
        return demo || equipment?.ready == true
    }
    var scale: ResistanceScale? {
        guard connected, ["BIKE","ELLIPTICAL","ROWER"].contains(machine) else { return nil }
        if demo { return machine == "ROWER" ? nil : .demo }
        return equipment?.scale
    }
    // A reported range can be used for display and the historical snapshot.
    // Only the transport-checked scale above can authorize a control.
    var measurementScale:ResistanceScale? {
        if demo { return scale }
        guard connected,let range = equipment?.decoder?.levels else { return nil }
        return ResistanceScale(minimum:range.min,maximum:range.max,increment:range.increment)
    }
    func level(for percent:Int) -> Double? { scale?.target(percent) }
    var canWrite:Bool {
        inUse && !busy && review == nil && recorder?.workout.waitingForChoice != true && scale != nil &&
            (recorder.map { eligible($0.workout) } ?? controlOnly) &&
            (demo || equipment?.acceptsLevel == true) && issuedLevel?.phase(at:now) != .sending
    }
    private var adjustmentBase:Double? { demo ? live?.resistance : equipment?.adjustmentBase }
    var controlLevel:Double? {
        if let feedback, ![.failed,.matched].contains(feedback.phase(at:now)) { return feedback.target }
        return adjustmentBase
    }
    var device: String {
        #if DEBUG && targetEnvironment(simulator)
        if demo && ProcessInfo.processInfo.arguments.contains("-mbepFixture") { return "MB-EP · Demo" }
        #endif
        return demo ? "OpenMOBI Demo" : equipment?.item.name ?? ""
    }
    var family: String { demo ? "DEMO" : equipment?.decoder?.family ?? "UNKNOWN" }
    var machine: String { demo ? demoMachine : equipment?.decoder?.equipment ?? "UNKNOWN" }

    init() {
        notifications.open = { [weak self] info in
            guard let self else { return }
            if TrainingNotice.current(info,active:self.inUse ? self.displayID : nil) != nil {
                self.showTraining = true
                self.route(to:self.owner)
            } else if !self.inUse,info["workout"] == nil {
                self.deviceRoute = UUID()
            }
        }
        notifications.setup()
        display.restore = { [weak self] id, origin in
            guard let self, self.inUse, self.displayID == id else { return }
            var transaction = Transaction(animation:nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if !self.showTraining { self.showTraining = true }
                self.route(to:self.owner ?? origin)
            }
        }
        display.restoreEnded = { [weak self] in
            if self?.restoreWindow != nil { self?.restoreWindow = nil }
        }
        display.restoreTransitionEnded = { [weak self] id,window in
            // Multiple iPad scenes may all be foregroundActive even when the
            // read-only dashboard covers the window with the enabled controls.
            guard let self,self.inUse,self.showTraining,self.displayID == id,
                  self.owner == window,self.sessions.count > 1,let key = self.sessions[window],
                  let target = UIApplication.shared.connectedScenes.first(where:{ $0.session.persistentIdentifier == key }),
                  target.activationState == .foregroundActive || target.activationState == .foregroundInactive else { return }
            self.display.trace("focusOwner")
            UIApplication.shared.requestSceneSessionActivation(target.session,userActivity:nil,options:nil)
        }
        radio.changed = { [weak self] in
            guard let self else { return }
            if !self.connected { self.lostConnection() }
            else if !self.demo && self.scale == nil && self.feedback != nil { self.clearLevel() }
            if !self.demo && !self.radio.links.isEmpty && !self.background { self.notifications.request() }
            self.statusNotice()
            self.reloadDisplay()
            self.objectWillChange.send()
        }
        radio.measurement = { [weak self] in
            guard let self, self.pendingStart != nil, !self.demo else { return }
            self.checkPendingStart(self.equipment?.packet().map(Reading.decode))
        }
        radio.weight = { [weak self] in Int(self?.current?.weight ?? 70) }
        radio.remember = { [weak self] in self?.remember($0,heart:$1,machine:$2) }
        radio.feedback = { [weak self] level in self?.observe(level) }
        radio.sent = { [weak self] ok in
            guard let self, self.issuedLevel != nil else { return }
            if ok { self.issuedLevel?.sentAt = self.uptime } else { self.issuedLevel?.failed = true }
            if !self.demo {
                self.radio.event(ok ? "level-set" : "level-failed",endpoint:"request=\(self.levelRequest)")
            }
        }
        load()
        #if DEBUG && targetEnvironment(simulator)
        if radio.emptyFixture && ProcessInfo.processInfo.arguments.contains("-savedFixture") && library.saved.isEmpty {
            updateLibrary {
                $0.remember(SavedDevice(id:"00000000-0000-4000-8000-000000000001",name:"QA · cycle",machine:"BIKE",heart:false,local:true))
                $0.remember(SavedDevice(id:"00000000-0000-4000-8000-000000000002",name:"QA · heart",machine:"HEART",heart:true,local:true))
                $0.remember(SavedDevice(id:"02:00:00:00:00:03",name:"QA · imported",machine:"ROWER",heart:false))
            }
        }
        let home = ProcessInfo.processInfo.arguments.contains("-homeFixture")
        if home || ProcessInfo.processInfo.arguments.contains("-languageFixture"), current == nil, recorder == nil,
           ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"].flatMap(UUID.init(uuidString:)) != nil {
            var person = Profile(name:home ? "QA Backup" : "QA")
            if home { person.preferences.theme = "light" }
            let oldPlan = home && ProcessInfo.processInfo.arguments.contains("-oldPlanFixture")
            if oldPlan {
                person.legacyHints = #"{"version":1,"target_cadence":26,"personal_hints":"{\"frequency\":{\"ROWER\":{\"enabled\":true,\"lower\":21,\"upper\":30}},\"heart\":{\"enabled\":true,\"lower\":104},\"sound\":true,\"vibration\":false}"}"#
            }
            updateLibrary {
                try $0.save(person)
                $0.selected = person.id
                if !home { $0.policy = .remember }
                if oldPlan {
                    $0.plans.append(Program(title:"Old workout",owner:person.id,stages:[Stage(target:180,percent:35)]))
                    $0.plans.append(Program(title:"Incline",machine:"TREADMILL",owner:person.id,
                                            stages:[Stage(speed:2.5,incline:-2)]))
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-demoFixture") {
            if ProcessInfo.processInfo.arguments.contains("-delayedFeedback") { feedbackDelay = 140 }
            if current == nil && recorder == nil {
                var person = Profile(name:"QA")
                // Same synthetic user, display order and saved levels as V030LiveLayoutTest.
                if ProcessInfo.processInfo.arguments.contains("-dashboardReference"),
                   ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"].flatMap(UUID.init(uuidString:)) != nil {
                    person.name = "小林"
                    person.weight = 65
                    person.preferences.theme = ProcessInfo.processInfo.arguments.contains("-darkReference") ? "dark" : "light"
                    person.preferences.metrics["training.ELLIPTICAL"] = ["cadence","heart_rate","distance","calories","power","speed"]
                    person.preferences.quickLevels["demo.ELLIPTICAL"] = [4,8,12,18]
                }
                if ProcessInfo.processInfo.arguments.contains("-overlayReference"),
                   ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"].flatMap(UUID.init(uuidString:)) != nil {
                    // V030OverlayRefinementTest, including the two unrecorded totals.
                    person.name = "林 Overlay"
                    person.preferences.theme = "light"
                    let fields = ["cadence","heart_rate","power","speed","distance","calories"]
                    person.preferences.metrics["compact.ELLIPTICAL"] = Array(fields.prefix(2))
                    person.preferences.metrics["expanded.ELLIPTICAL"] = fields
                }
                updateLibrary { try $0.save(person); $0.selected = person.id; $0.policy = .remember }
            }
            if ProcessInfo.processInfo.arguments.contains("-shortProgram"),
               ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"].flatMap(UUID.init(uuidString:)) != nil,
               let user = current, !library.personal.contains(where:{ $0.id == "training-test" }) {
                let steps = [Stage(target:25,percent:15),Stage(kind:"RECOVERY",target:10,percent:5)]
                var p = Program(id:"training-test",title:"Two stages",machine:"ELLIPTICAL",owner:user.id,stages:steps)
                if counterFixture != nil {
                    p.stages[1].condition = "DISTANCE"
                    p.stages[1].target = 200
                }
                if ProcessInfo.processInfo.arguments.contains("-rangeFixture") {
                    p.stages[0].target = 90
                    p.frequency = Bounds(mode:"CUSTOM",lower:80)
                    p.heart = Bounds(mode:"CUSTOM",upper:100)
                    p.stages[1].frequency = Bounds(mode:"OFF")
                    p.stages[1].heart = Bounds(mode:"CUSTOM",lower:95,upper:125)
                }
                updateLibrary { $0.plans.append(p) }
            }
            smallFixture = SmallEquipmentFixture(arguments:ProcessInfo.processInfo.arguments,now:uptime)
            switchMode(true,type:smallFixture?.machine ?? "ELLIPTICAL")
        }
        #endif
        timer = Timer(timeInterval:1, repeats:true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer!, forMode:.common)
    }

    private func lostConnection() {
        if pendingStart != nil {
            pendingStart = nil
            notice = "disconnected"
        }
        live = nil
        clearLevel()
        pause()
    }

    func register(_ window:UUID) {
        windows.register(window)
        if restoreWindow != nil && owner == window { restoreWindow = window }
    }

    func claim(_ window: UUID) {
        let previous = owner
        windows.claim(window)
        if owner != previous { cancelQueuedLevel() }
        if owner == window, selection?.window != window { selection = nil }
        if owner == window, restoreWindow != nil { restoreWindow = window }
    }

    func release(_ window: UUID) {
        setDashboardVisible(false,in:window)
        sessions[window] = nil
        if owner == window { cancelQueuedLevel() }
        windows.remove(window)
        if selection?.window == window { selection = nil }
        if restoreWindow == window,let owner { route(to:owner) }
    }

    func refreshHistory() throws {
        if let store { records = try store.list().filter { $0.end != nil } }
    }

    func retryStorage() {
        guard store == nil else { return }
        load(retrying:true)
    }

    private func load(retrying:Bool = false) {
        do {
            var base = try FileManager.default.url(for:.applicationSupportDirectory, in:.userDomainMask,
                                                    appropriateFor:nil, create:true)
            #if DEBUG && targetEnvironment(simulator)
            if let name = ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"], let isolated = UUID(uuidString: name) {
                base = base.appendingPathComponent("SimulatorTests").appendingPathComponent(isolated.uuidString)
                if !retrying && ProcessInfo.processInfo.arguments.contains("-failFirstStoreOpen") {
                    throw CocoaError(.fileReadUnknown)
                }
            }
            #endif
            let next = try History(root:base.appendingPathComponent("Workouts"))
            radio.log = try? DiagnosticLog(root:base)
            radio.event("app-start")
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-pipMeasure"),
               UUID(uuidString:ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"] ?? "") != nil {
                display.measure(in:next.root)
            }
            #endif
            #if DEBUG
            try next.importDemoIfNeeded()
            #endif
            var people = try next.library()
            if people.devices == nil {
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"] != nil { people.devices = [] }
                #endif
                people.migrateSaved(.standard)
                try next.writeLibrary(people)
            }
            #if DEBUG && targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            let matched = args.contains("-matchedFixture")
            let curve = args.contains("-curveFixture")
            let claim = args.contains("-claimFixture")
            if matched || curve || claim || args.contains("-reportFixture"), people.profiles.isEmpty, try next.list().isEmpty,
               let name = ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"], UUID(uuidString:name) != nil {
                // Synthetic Room rows only. The legacy claim archive has an
                // unassigned workout and no selected profile on either platform.
                let source = claim ? "claim" : (matched ? "matched" : (curve ? "curve" : "reports"))
                let url = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
                    .appendingPathComponent("OpenMOBI-"+source+"-v037/input.zip")
                let incoming = try BackupTransfer.stage(url,base:next)
                let single = curve || claim
                guard incoming.summary.sessions == (single ? 1 : 6), incoming.summary.samples == (matched ? 1446 : (single ? 61 : 366)),
                      incoming.summary.profiles == (matched ? 2 : 1), incoming.summary.conflicts == 0,
                      !claim || incoming.summary.programs == 2 else { throw TransferError.format }
                _ = try incoming.restore(into:next)
                people = try next.library()
                if !claim {
                    people.selected = people.available.first(where:{ !matched || $0.name == "小林" })?.id
                    guard people.selected != nil else { throw TransferError.format }
                    people.policy = matched ? .each : .remember
                    let dark = args.contains("-imperialReport")
                    people.preferences.imperial = dark
                    people.preferences.theme = dark ? "dark" : "light"
                    try next.writeLibrary(people)
                }
            }
            if args.contains("-totalsFixture"), people.profiles.isEmpty, try next.list().isEmpty,
               let name = ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"], UUID(uuidString:name) != nil {
                let user = Profile(name:"QA")
                try people.save(user)
                people.selected = user.id
                people.policy = .remember
                try next.writeLibrary(people)
                // Match V020ExperienceTest's long live counters and the observed
                // totals of its 11 preceding synthetic entries. No real data.
                let date = Date()
                for i in 0...12 {
                    var w = Workout(device:"QA",machine:"ELLIPTICAL",family:"DEMO",staged:false,start:date)
                    w.owner = user.id
                    w.startedUser = user.id
                    w.startedName = user.name
                    w.estimatedCalories = true
                    w.estimatedDistance = true
                    if i < 11 {
                        w.elapsed = (i == 10 ? 1081 : 1100) * 60_000
                        w.distance = i == 10 ? 1_011_200 : 900_000
                        w.calories = i == 10 ? 10_771 : 9_000
                    } else if i == 11 {
                        w.importedDemo = false
                        w.elapsed = 59_999_940_000
                        w.distance = 999_999_990
                        w.calories = 9_999_999
                    } else {
                        w.elapsed = 359_999_000
                        w.distance = 9_999_999
                        w.calories = 99_999
                        try next.commit(w,point:Point(id:w.elapsed,value:Reading(cadence:62,resistance:16,heart:121)))
                        continue
                    }
                    w.end = date.addingTimeInterval(Double(w.elapsed)/1000)
                    try next.commit(w)
                }
            }
            if args.contains("-browserFixture"), people.profiles.isEmpty, try next.list().isEmpty,
               let name = ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"], UUID(uuidString:name) != nil {
                // RecordsBrowserTest's UUID.nameUUIDFromBytes("alpha7-browser-N")
                // inputs. Include the historical archive flag on January's entry.
                let ids = ["bc58bb26-fca8-3595-962e-667b6439330c","3ac41fcc-e04d-338e-9546-07e8cc5b6490",
                           "439ea264-cd04-3076-a6b5-10813abf7b4d"]
                let user = Profile(name:"QA")
                try people.save(user)
                people.selected = user.id
                people.policy = .remember
                people.preferences.theme = "light"
                try next.writeLibrary(people)
                let calendar = Calendar(identifier:.gregorian)
                let now = Date()
                let old = calendar.component(.year,from:now)-2
                let dates = [calendar.date(bySettingHour:9,minute:0,second:0,of:now),
                             calendar.date(from:DateComponents(year:old,month:1,day:8,hour:9)),
                             calendar.date(from:DateComponents(year:old,month:8,day:18,hour:9))]
                for (i,date) in dates.enumerated() {
                    guard let start = date,let id = UUID(uuidString:ids[i]) else { throw TransferError.format }
                    var w = Workout(device:"Browser fixture \(i)",machine:"ELLIPTICAL",family:"DEMO",staged:false,id:id,start:start)
                    w.owner = user.id
                    w.status = "completed"
                    w.archived = i == 1
                    w.elapsed = 2_400_000
                    w.distance = 5_000
                    w.calories = 300
                    w.end = start.addingTimeInterval(2400)
                    try next.commit(w)
                }
            }
            if args.contains("-ownerFixture"), people.profiles.isEmpty, try next.list().isEmpty,
               let name = ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"], UUID(uuidString:name) != nil {
                let primary = Profile(id:"22751838-9290-4624-afa5-c40b27837041",name:"QA North",weight:65)
                let second = Profile(id:"22751838-9290-4624-afa5-c40b27837042",name:"QA East")
                try people.save(primary)
                if args.contains("-ownerPair") { try people.save(second) }
                people.selected = primary.id
                people.policy = .remember
                try next.writeLibrary(people)
                // One saved workout and one unassigned older recording. Both
                // remain local to this simulator's unique test database.
                for old in [false,true] {
                    let date = Date().addingTimeInterval(old ? -45*86400 : -120)
                    var w = Workout(device:"QA",machine:"BIKE",family:"DEMO",staged:false,start:date)
                    if !old {
                        w.startedName = primary.name
                        w.owner = primary.id
                        w.startedUser = primary.id
                        w.weight = primary.weight
                        w.weightSource = "user"
                    }
                    w.workoutName = old ? "QA Legacy" : "QA Ride"
                    w.elapsed = 1000
                    w.end = date.addingTimeInterval(1)
                    try next.commit(w,point:Point(id:1000,value:Reading(cadence:60,watts:80)))
                }
            }
            #endif
            let items = try next.list()
            let restored = try items.first(where:{ $0.end == nil }).map {
                try next.recover($0)
            }
            store = next
            #if DEBUG
            demo = restored?.workout.demo == true
            demoStart = uptime
            demoMachine = restored?.workout.machine ?? "ELLIPTICAL"
            // Only restore the simulator's observed level. Never replay a
            // pending target or send a command to a reconnected peripheral.
            if demo,let measured = restored?.recent.last?.value.resistance,
               ResistanceScale.demo.contains(measured),let level = Int(exactly:measured) {
                demoLevel = level
            }
            #endif
            recorder = restored
            applyLibrary(people)
            showTraining = restored != nil
            records = items.filter { $0.end != nil }
            staged = restored?.workout.staged ?? false
            storageError = false
        } catch {
            // The root already explains an initial failure. Give feedback
            // after a failed retry and keep the recovery action available.
            storageError = retrying
        }
    }

    #if DEBUG
    func switchMode(_ simulated: Bool, type: String = "ELLIPTICAL") {
        guard !identityLocked, machines.contains(type), simulated != demo || (simulated && demoMachine != type) else { return }
        selection = nil
        controlOnly = false
        showTraining = false
        radio.disconnect(true)
        radio.disconnect(false)
        demo = simulated
        demoMachine = type
        display.clear()
        monitoringID = UUID()
        radio.stop()
        self.simulated = DemoTelemetry()
        demoLevel = 1
        #if targetEnvironment(simulator)
        replay = AppleDecoder(name:"MB-EP", discovered:"ffe0")
        if replayEnabled { demoLevel = 6 }
        #endif
        demoStart = uptime
        clearLevel()
        live = nil
        reloadDisplay()
        tick()
    }
    #endif

    func tick() {
        now = uptime
        defer { updateDisplay(); if background || equipment?.syncInterrupted == true { statusNotice() } }
        var value: Reading?
        var packet: Metrics?
        #if DEBUG
        if demo {
            guard connected else { return }
            #if targetEnvironment(simulator)
            if let smallFixture, smallFixture.machine == machine {
                packet = smallFixture.packet(now)
                value = packet.map(Reading.decode)
            } else if replayEnabled {
                value = replaySample()
            } else {
                value = simulated.sample(machine:machine,now:now,workout:recorder?.workout,moving:inUse,level:demoLevel)
            }
            #else
            value = simulated.sample(machine:machine,now:now,workout:recorder?.workout,moving:inUse,level:demoLevel)
            #endif
        }
        #endif
        if !demo {
            if inUse { equipment?.decoder?.activeSecond() }
            packet = equipment?.packet()
            value = packet.map(Reading.decode)
            if let pulse = radio.links[true]?.pulse ?? equipment?.pulse {
                if value == nil { value = Reading() }
                value?.heart = pulse
            }
        }
        if feedback?.readable == false { value?.resistance = nil }
        #if DEBUG && targetEnvironment(simulator)
        if demo, let counterFixture, recorder == nil {
            counterFixture.filter(&value, pending:pendingStart, now:now)
            if pendingStart != nil {
                live = value
                checkPendingStart(value)
                return
            }
        }
        #endif
        live = value
        guard var next = recorder, next.running, let store else { return }
        // Recorder already deduplicates by active second. A delayed UI tick
        // during rotation must not suppress the following second's reading.
        let oldStage = next.workout.stage
        let point = next.sample(value,at:now,raw:packet,source:equipment?.decoder)
        if next.workout.elapsed >= 604_800_000 { next.pause(now) }
        do {
            try store.commit(next.workout,point:point)
            recorder = next
        } catch {
            // next and the previous state shared the transient KMP accumulator.
            if let old = recorder { recorder = Recorder(old.workout,tail:old.recent) }
            stopIntent()
            storageError = true
            return
        }
        if !next.running { stopIntent(); automatic = false; equipment?.training(2); return }
        if oldStage != next.workout.stage {
            if automatic { stopIntent() } else { stopSpeech() }
        }
        let missingRate = next.workout.machine == "TREADMILL" ? value?.stepRate == nil : value?.cadence == nil
        if (missingRate && hints.frequency.position != .unavailable) ||
            ((value?.heart ?? 0) <= 0 && hints.heart.position != .unavailable) { stopSpeech() }
        if hints.sample(next.workout,value:value,at:now), let plan = next.workout.program {
            if plan.vibration { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
            if plan.sound {
                let rows: [(String, RangeMonitor.Position)] = [("hint_frequency",hints.frequency.position),("heart_rate",hints.heart.position)]
                let status = rows.filter { $0.1 == .below || $0.1 == .above }.map { label($0.0) + " " + label($0.1.rawValue) }
                let spoken = AVSpeechUtterance(string:status.joined(separator:", "))
                spoken.voice = AVSpeechSynthesisVoice(language:locale.identifier.replacingOccurrences(of:"_",with:"-"))
                speaker.speak(spoken)
            }
        }
        guard automatic, canWrite, demo || equipment?.canWrite == true,
              let index = next.workout.stage, let percent = next.workout.currentStage?.percent,
              let scale, let goal = level(for:percent),
              let target = controller.step(stage:index,goal:goal,actual:adjustmentBase,revision:revision,
                                           feedback:feedback,now:now,scale:scale) else { return }
        sendLevel(target)
    }

    #if DEBUG && targetEnvironment(simulator)
    private func replaySample() -> Reading? {
        let t = now - demoStart
        if let sent = demoSent, now - sent >= feedbackDelay, let target = feedback?.target {
            demoLevel = Int(target)
            demoSent = nil
        }
        let interval = Int((30000 / (60 + sin(t/8)*7)).rounded())
        let frame = Data([0xab,4,17,11,17,0,9,0,0,UInt8(interval >> 8),
                          UInt8(interval & 255),0,0,UInt8(demoLevel),UInt8(110 + Int(8*sin(t/30)))])
        let stamp = Int64(now*1000)
        guard replay.input(key:"ffe4",bytes:bytes(frame),now:stamp) else { return nil }
        if let level = replay.freshLevel { observe(level.doubleValue) }
        if inUse { replay.activeSecond() }
        return Reading.decode(replay.reading(now:stamp))
    }
    #endif

    private func observe(_ level:Double) {
        revision &+= 1
        if issuedLevel?.reading != level { issuedLevel?.reading = level }
    }

    private func cancelQueuedLevel() {
        if manualLevels.pending != nil { manualLevels.cancel() }
    }

    func clearLevel() {
        cancelQueuedLevel()
        equipment?.cancelLevel()
        issuedLevel = nil
        demoSent = nil
    }

    private func stopIntent() {
        clearLevel()
        controller = StageController()
        hints.reset()
        stopSpeech()
    }

    func toggleHints(for id:UUID) {
        guard recorder?.workout.id == id else { return }
        hints.muted.toggle()
        if hints.muted { stopSpeech() }
    }

    private func stopSpeech() {
        if speaker.isSpeaking { speaker.stopSpeaking(at:.immediate) }
    }

    func setAutomatic(_ enabled:Bool) {
        guard let w = recorder?.workout, w.program != nil, w.position?.finished == nil,
              !enabled || canWrite else { return }
        stopIntent()
        automatic = enabled
    }

    func saveCompleted(_ id:UUID, in window:UUID) {
        guard owner == window, review == nil, savingCompletion == nil, store != nil,
              let workout = recorder?.workout,
              id == workout.id, workout.waitingForChoice else { return }
        // Reserve the decision for the whole app before yielding to the UI.
        // The user may move the workout to another window during the save.
        savingCompletion = id
        Task { @MainActor in
            defer { savingCompletion = nil }
            #if DEBUG && targetEnvironment(simulator)
            if demo && failOneSave && ProcessInfo.processInfo.arguments.contains("-delayCompletedSave") {
                try? await Task.sleep(nanoseconds:5_000_000_000)
            }
            #endif
            await Task.yield()
            guard savingCompletion == id, let active = recorder?.workout,
                  active.id == id, active.waitingForChoice else { return }
            commitFinish(id)
        }
    }

    var canContinueCompleted:Bool {
        guard let w = recorder?.workout, w.waitingForChoice, review == nil, savingCompletion == nil else { return false }
        return eligible(w)
    }

    func continueManually(_ id:UUID, in window:UUID) {
        guard owner == window, var next = recorder, id == next.workout.id,
              next.workout.waitingForChoice, review == nil, savingCompletion == nil, let store,
              eligible(next.workout) else { return }
        next.workout.position?.pending = false
        do { try store.commit(next.workout) } catch { failedCompletion = id; return }
        failedCompletion = nil
        recorder = next
        automatic = false
        stopIntent()
        resume()
    }

    private var counterConnection: UUID? {
        guard connected else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        if demo, counterFixture != nil { return monitoringID }
        #endif
        return demo ? nil : equipment?.connectionID
    }

    func cancelPendingStart() { pendingStart = nil }

    private func checkPendingStart(_ reading: Reading?) {
        guard let request = pendingStart else { return }
        let decision = request.decision(at:uptime,user:current?.id,machine:machine,
                                        connection:counterConnection,reading:reading)
        switch decision {
        case .wait: return
        case .invalidated:
            pendingStart = nil
            notice = "disconnected"
        case .expired:
            pendingStart = nil
            notice = "sensor_required"
        case .start:
            pendingStart = nil
            live = reading
            commitStart(request.program)
        }
    }

    func beginRecording(_ program: Program?) {
        guard !identityLocked, connected, store != nil, machine != "UNKNOWN" else { return }
        guard let user = current else { return }
        if let program {
            guard program.machine == machine && (program.builtin || program.owner == user.id) else {
                notice = "workout_machine_changed"; return
            }
            // Re-read the current link after identity confirmation. A value
            // still on the dashboard may belong to a previous connection.
            let reading = demo ? live : equipment?.packet().map(Reading.decode)
            if !PendingProgramStart.hasCounters(for:program,in:reading) {
                guard let connection = counterConnection else { notice = "sensor_required"; return }
                let request = PendingProgramStart(program:program,userID:user.id,
                                                  connectionID:connection,requestedAt:uptime)
                cancelQueuedLevel()
                pendingStart = request
                let ticket = request.id
                DispatchQueue.main.asyncAfter(deadline:.now() + PendingProgramStart.timeout) { [weak self] in
                    guard let self, self.pendingStart?.id == ticket else { return }
                    self.pendingStart = nil
                    self.notice = "sensor_required"
                }
                return
            }
        }
        commitStart(program)
    }

    private func commitStart(_ program: Program?) {
        guard !identityLocked, connected, let store, let user = current else { return }
        var w = Workout(device:device, machine:machine, family:family, staged: program != nil)
        w.peripheralID = demo ? nil : equipment?.item.id
        w.owner = user.id
        w.startedUser = user.id
        w.startedName = user.name
        w.weight = user.weight ?? 70
        w.met = user.met
        w.weightSource = user.weight == nil ? "default" : user.id == Profile.legacy ? "legacy" : "user"
        w.metSource = user.metSource
        w.program = program
        if program != nil { w.position = StageProgress(distance:0,strokes:0) }
        w.workoutName = program?.name ?? label("free_training")
        do {
            w.capabilities = try CapabilitySnapshot.capture(w,level:scale != nil,
                feedback:demo || equipment?.decoder?.feedbackExpected == true,live:live,scale:measurementScale)
            try store.commit(w)
            display.clear()
            stopIntent()
            hints = WorkoutHints()
            automatic = program != nil && level(for:100) != nil
            recorder = Recorder(w)
            controlOnly = false
            result = nil
            showTraining = true
            #if DEBUG && targetEnvironment(simulator)
            if demo { replay.reset() }
            #endif
            if !demo { equipment?.decoder?.reset() }
            resume()
        } catch { storageError = true }
    }

    private func eligible(_ w:Workout) -> Bool {
        w.family == family && w.machine == machine && w.demo == demo &&
            (demo || (equipment?.item.id != nil && (w.peripheralID ?? recordingEquipment) == equipment?.item.id)) &&
            connected && w.elapsed < 604_800_000
    }

    func resume() {
        guard let w = recorder?.workout, !w.waitingForChoice, recorder?.running == false else { return }
        guard eligible(w) else { notice = "workout_machine_changed"; return }
        let stamp = uptime
        #if DEBUG
        if demo { simulated.align(stamp) }
        #endif
        if demo {
            recorder?.resume(stamp,baseline:live)
        } else {
            recorder?.resume(stamp,raw:equipment?.packet())
        }
        if let deadline = recorder?.nextSampleDeadline {
            timer?.fireDate = Date(timeIntervalSinceNow:deadline - uptime)
        }
        equipment?.training(1)
    }

    func pause() {
        do { try pauseRecording() } catch { storageError = true }
    }
    private func pauseRecording() throws {
        guard recorder?.running == true else { return }
        recorder?.pause(uptime)
        stopIntent()
        equipment?.training(2)
        if let w = recorder?.workout { try store?.commit(w) }
    }

    func askFinish(in window:UUID) {
        guard owner == window, savingCompletion == nil else { return }
        cancelQueuedLevel()
        review = recorder?.workout.id
    }
    func cancelFinish(in window:UUID) {
        if owner == window { review = nil }
    }
    func finish(id: UUID, in window:UUID) {
        guard owner == window, id == review, savingCompletion == nil else { return }
        commitFinish(id)
    }
    private func commitFinish(_ id:UUID) {
        guard id == recorder?.workout.id, let store else { return }
        do {
            try pauseRecording()
            guard var w = recorder?.workout else { return }
            w.end = Date()
            w.status = w.position?.finished == nil ? "stopped" : "completed"
            w.position?.pending = false
            #if DEBUG && targetEnvironment(simulator)
            // Exercise a real transaction rollback, scoped to this test
            // connection and its first attempt to commit a completed demo.
            let reject = demo && failOneSave
            if reject {
                failOneSave = false
                try store.db.execute("""
                    CREATE TEMP TRIGGER reject_one_save BEFORE UPDATE OF ended ON sessions
                    WHEN NEW.ended IS NOT NULL BEGIN SELECT RAISE(ABORT,'test save failure'); END
                    """)
            }
            defer { if reject { try? store.db.execute("DROP TRIGGER IF EXISTS temp.reject_one_save") } }
            #endif
            try store.commit(w)
            records.insert(w,at:0)
            #if DEBUG && targetEnvironment(simulator)
            if demo && ProcessInfo.processInfo.arguments.contains("-exportTest") {
                do {
                    let output = store.root.appendingPathComponent(w.id.uuidString)
                    try FileManager.default.createDirectory(at:output,withIntermediateDirectories:false)
                    try Exchange.sessions(w).write(to:output.appendingPathComponent("sessions.csv"),atomically:true,encoding:.utf8)
                    try store.writeSamples(w,to:output.appendingPathComponent("samples.csv"))
                    try String(recorder?.recent.count ?? 0).write(to:output.appendingPathComponent("rolling-count.txt"),atomically:true,encoding:.utf8)
                } catch { storageError = true }
            }
            #endif
            equipment?.training(0)
            if sessions.count > 1, let window = owner, let key = sessions[window],
               display.session == id, display.playing, !background {
                display.clearForReport { [weak self] in
                    guard let self, self.result?.id == id, !self.inUse, !self.background,
                          self.owner == window, self.sessions[window] == key, self.sessions.count > 1,
                          UIApplication.shared.isProtectedDataAvailable,
                          UIApplication.shared.applicationState != .background,
                          let scene = UIApplication.shared.connectedScenes.first(where:{
                              $0.session.persistentIdentifier == key
                          }) else { return }
                    self.display.trace("focusReport")
                    UIApplication.shared.requestSceneSessionActivation(scene.session,userActivity:nil,options:nil)
                }
            } else { display.clear() }
            monitoringID = UUID()
            recorder = nil
            failedCompletion = nil
            automatic = false
            showTraining = false
            result = w
            review = nil
            clearLevel()
        } catch {
            // The failed transaction leaves an active, paused workout. Retire
            // the old confirmation so a delayed action cannot finish it.
            review = nil
            if recorder?.workout.waitingForChoice == true { failedCompletion = id }
            else { storageError = true }
        }
    }

    func change(_ step: Int) {
        guard canWrite, let scale,let value = scale.next(controlLevel ?? scale.minimum,step) else { return }
        adjust(to:value)
    }

    func adjust(to target:Double) {
        guard canWrite, scale?.contains(target) == true else { return }
        if !demo {
            guard let scope = manualScope, let link = equipment else { return }
            let delay = link.nextLevelAt - Int64(uptime * 1000)
            if delay > 0 {
                automatic = false
                controller = StageController()
                issuedLevel = nil
                let id = manualLevels.replace(target,scope:scope,due:link.nextLevelAt)
                DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(Int(delay))) { [weak self] in
                    self?.dispatchManual(id)
                }
                return
            }
        }
        cancelQueuedLevel()
        automatic = false
        controller = StageController()
        sendLevel(target)
    }

    private var manualScope:ManualLevels.Scope? {
        guard !demo, !background, let link = equipment, let owner, let scale,
              let decoder = link.decoder else { return nil }
        return .init(connection:link.connectionID,session:displayID,window:owner,
                     scale:scale,readable:decoder.feedbackExpected)
    }

    private func dispatchManual(_ id:UUID) {
        guard manualLevels.pending?.id == id else { return }
        let scope = manualScope
        guard let target = manualLevels.take(id,scope:scope,now:Int64(uptime * 1000)),
              !automatic, equipment?.canWrite == true else { return }
        sendLevel(target)
    }

    private func sendLevel(_ target:Double) {
        guard canWrite, demo || equipment?.canWrite == true, scale?.contains(target) == true else { return }
        #if DEBUG && targetEnvironment(simulator)
        testCommands += 1
        #endif
        levelRequest &+= 1
        issuedLevel = Feedback(target:target, readable:demo || equipment?.decoder?.feedbackExpected == true)
        #if DEBUG && targetEnvironment(simulator)
        if demo && replayFaults {
            attempt += 1
            switch attempt {
            case 1:
                DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
                    guard let self, self.demo, self.attempt == 1, self.feedback != nil else { return }
                    self.radio.sent(false)
                }
            case 2:
                live?.resistance = nil
                issuedLevel = Feedback(target:target, readable:false,sentAt:uptime)
            default:
                interrupted = true
                lostConnection()
            }
            return
        }
        #endif
        #if DEBUG
        if demo {
            issuedLevel?.sentAt = uptime
            #if targetEnvironment(simulator)
            if replayEnabled { demoSent = uptime; return }
            #endif
            demoLevel = Int(target)
            live?.resistance = Double(target)
            observe(target)
            return
        }
        #endif
        radio.event("level-request",endpoint:"request=\(levelRequest) revision=\(revision)")
        equipment?.setLevel(target)
    }

    func points(_ w: Workout) throws -> [Point] {
        guard let store else { throw CocoaError(.fileReadNoSuchFile) }
        return try store.points(w)
    }

    func prune(before cutoff: Date, confirmed: Set<UUID>, window: UUID) {
        guard canModifyRecords, owner == window, let store, !confirmed.isEmpty else { return }
        let affected = records.filter { $0.end.map { $0 < cutoff } == true }
        guard Set(affected.map(\.id)) == confirmed else { return }
        do {
            try store.prune(before: cutoff, confirmed: confirmed)
            records = try store.list().filter { $0.end != nil }
        } catch { storageError = true }
    }
}
