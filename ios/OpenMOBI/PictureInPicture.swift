import AVKit
import VideoToolbox
import SwiftUI

// Confined to the audio queue. An old deactivation must finish before
// a subsequent request can replace the original category.
private final class DisplayAudio: @unchecked Sendable {
    private var original: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    func activate() -> Bool {
        let audio = AVAudioSession.sharedInstance()
        original = (audio.category, audio.mode, audio.categoryOptions)
        do {
            try audio.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try audio.setActive(true)
            return true
        } catch {
            release()
            return false
        }
    }

    func release() {
        guard let (category, mode, options) = original else { return }
        original = nil
        let audio = AVAudioSession.sharedInstance()
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(category, mode: mode, options: options)
    }
}

@MainActor
final class PictureInPictureCoordinator: NSObject, ObservableObject, @preconcurrency AVPictureInPictureControllerDelegate,
                                         @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
    enum State: String { case idle, preparing, ready, starting, active, suspended, stopping, unavailable, failed }
    @Published private(set) var state = State.idle
    @Published private(set) var paused = false
    @Published private(set) var caption = ""
    private(set) var session: UUID?
    private(set) var origin: UUID?
    private(set) var controller: AVPictureInPictureController?
    private(set) var layer = AVSampleBufferDisplayLayer()
    private var observations: [NSKeyValueObservation] = []
    private let worker = DispatchQueue(label: "OpenMOBI.frames", qos: .userInitiated)
    private let renderer: any WorkoutFrameRendering
    private var rendering = false
    private var next: WorkoutDisplaySnapshot?
    private var current: WorkoutDisplaySnapshot?
    private var visible = false
    private var canDisplayData = UIApplication.shared.isProtectedDataAvailable
    private var generation = 0
    private var width = 800
    private(set) var darkInterface = false
    func updateAppearance(_ dark:Bool) { darkInterface = dark }
    private var firstFrame = false
    private let audioQueue = DispatchQueue(label: "OpenMOBI.audio")
    private let audio = DisplayAudio()
    private var request: UUID?
    private var audioActive = false
    private var automatic = false
    private var disabledSession:UUID?
    @Published private(set) var previewImage:CGImage?
    private var previewWindow:UUID?

    // Popovers can measure multiple copies of their content. Share one
    // read-only image from the actual media frame, only while presented.
    func preview(_ open:Bool,in window:UUID) {
        if open {
            previewWindow = window
            if let current,canDisplayData,origin == window { submit(current) }
        } else if previewWindow == window {
            previewWindow = nil
            previewImage = nil
        }
    }

    func setAutomatic(_ enabled:Bool) {
        automatic = enabled
        updateAutomatic()
    }

    private func updateAutomatic() {
        guard let controller else { return }
        let allowed = automatic && visible && canDisplayData && firstFrame &&
            session != disabledSession && state != .failed && state != .stopping
        if allowed && !playing { prepareAudio() }
        let armed = allowed && audioActive
        if controller.canStartPictureInPictureAutomaticallyFromInline != armed {
            controller.canStartPictureInPictureAutomaticallyFromInline = armed
            trace("automatic=\(armed)")
        }
        if !allowed && !playing { releaseAudio() }
    }
    private var restores = 0
    private var stops = 0
    private var interruption: NSObjectProtocol?
    private var pendingRestore: ((Bool) -> Void)?
    private var route: UUID?
    private var requestedStop = false
    private var restoredPlayback = false
    private var backgroundWindow:UUID?
    private var reportStop:(controller:AVPictureInPictureController, finished:()->Void)?
    // A scene can go away before AVKit finishes closing its system window.
    // Keep only the affected workout's ID, never a frame or a new start request.
    @Published private(set) var closedSession: UUID?
    private var blockedSince: TimeInterval?
    init(renderer:any WorkoutFrameRendering = WorkoutFrameRenderer()) {
        self.renderer = renderer
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self,selector:#selector(protectionChanged(_:)),
                           name:UIApplication.protectedDataWillBecomeUnavailableNotification,object:nil)
        center.addObserver(self,selector:#selector(protectionChanged(_:)),
                           name:UIApplication.protectedDataDidBecomeAvailableNotification,object:nil)
    }

    @objc private func protectionChanged(_ note:Notification) {
        setProtectedDataAvailable(note.name == UIApplication.protectedDataDidBecomeAvailableNotification)
    }

    // Keep the recording independent of display protection. Invalidate any
    // queued drawing before releasing AVKit, and wait for a new sample on unlock.
    func setProtectedDataAvailable(_ value:Bool) {
        guard value != canDisplayData else { return }
        canDisplayData = value
        guard !value,session != nil else { return }
        trace("protected")
        current = nil
        discardImage()
        paused = false
        finishRestore(false)
        if playing {
            closedSession = session
            stop()
        }
        controller?.invalidatePlaybackState()
    }
    var restore: ((UUID, UUID) -> Void)?
    var restoreEnded: (() -> Void)?
    var restoreTransitionEnded: ((UUID, UUID) -> Void)?
    var playing: Bool { [.starting, .active, .suspended, .stopping].contains(state) }
    var canRequest: Bool { controller != nil && controller?.isPictureInPictureActive != true && firstFrame && !playing && visible }
    var spokenCaption: String {
        guard paused, !caption.isEmpty else { return caption }
        return loc("pipPaused") + ", " + caption
    }

    var buttonStatus: String {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-pipTrace") {
            return "\(state.rawValue) supported=\(AVPictureInPictureController.isPictureInPictureSupported()) possible=\(controller?.isPictureInPicturePossible == true) automatic=\(controller?.canStartPictureInPictureAutomaticallyFromInline == true) preview=\(previewImage != nil) \(frameCounts)"
        }
        #endif
        switch state {
        case .idle: return ""
        case .preparing: return loc("pipPreparing")
        case .ready: return loc("pipReady")
        case .starting: return loc("pipStarting")
        case .active: return loc(paused ? "pipPaused" : "pipActive")
        case .stopping: return loc("pipStopping")
        case .suspended, .failed: return loc("pipFailure")
        case .unavailable: return loc("pipOff")
        }
    }
    var needsUpdates: Bool { canDisplayData && (visible || playing) }
    private(set) var frames = 0
    private var replaced = 0
    private var blocked = 0

    #if DEBUG && targetEnvironment(simulator)
    private var frameCounts:String {
        "frames=\(frames) dropped=\(replaced+blocked) restores=\(restores) stops=\(stops) replaced=\(replaced) blocked=\(blocked)"
    }
    private var measurement:FileHandle?
    func measure(in root:URL) {
        let url = root.appendingPathComponent("display-times.txt")
        // Only for an isolated simulator run. Exclude identity and all readings.
        do {
            try Data().write(to:url,options:.withoutOverwriting)
            measurement = try FileHandle(forWritingTo:url)
        } catch { print("PiP timing unavailable") }
    }
    #endif

    func trace(_ event: String) {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-pipTrace") {
            let line = "PiP \(event) state=\(state.rawValue) \(frameCounts) uptime=\(ProcessInfo.processInfo.systemUptime)"
            if let measurement { try? measurement.write(contentsOf:Data((line+"\n").utf8)) }
            else { print(line) }
        }
        #endif
    }

    func attach(to view: UIView, session id: UUID, window: UUID) {
        if session != id { clear() }
        if !visible || origin != window { trace("attach") }
        visible = true
        darkInterface = view.traitCollection.userInterfaceStyle == .dark
        origin = window
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard session == nil else {
            if layer.superlayer !== view.layer {
                layer.removeFromSuperlayer()
                view.layer.addSublayer(layer)
            }
            layer.frame = view.bounds
            return
        }
        session = id
        layer.videoGravity = .resizeAspect
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        var timebase: CMTimebase?
        let host = CMClockGetHostTimeClock()
        if CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: host, timebaseOut: &timebase) == noErr,
           let timebase {
            CMTimebaseSetTime(timebase, time: CMClockGetTime(host))
            CMTimebaseSetRate(timebase, rate: 1)
            layer.controlTimebase = timebase
        }
        let supported = AVPictureInPictureController.isPictureInPictureSupported()
        trace("supported=\(supported)")
        guard supported else { state = .unavailable; return }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        let pip = AVPictureInPictureController(contentSource: source)
        pip.delegate = self
        pip.requiresLinearPlayback = true
        pip.canStartPictureInPictureAutomaticallyFromInline = false
        controller = pip
        state = .preparing
        observations = [
            pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] pip, _ in
                Task { @MainActor in
                    guard let self, pip === self.controller else { return }
                    self.trace("possible=\(pip.isPictureInPicturePossible)")
                    if self.state == .starting { self.attemptStart() }
                    else { self.readiness() }
                }
            },
            pip.observe(\.isPictureInPictureSuspended, options: [.new]) { [weak self] pip, _ in
                Task { @MainActor in
                    guard let self, pip === self.controller, pip.isPictureInPictureActive,
                          self.state == .active || self.state == .suspended else { return }
                    self.state = pip.isPictureInPictureSuspended ? .suspended : .active
                }
            }
        ]
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak pip] in
            guard let self, let pip, pip === self.controller, self.state == .preparing else { return }
            self.state = .unavailable
            self.trace("unavailable")
        }
    }

    func detach(_ view: UIView) {
        guard layer.superlayer === view.layer else { return }
        trace("detach")
        visible = false
        setAutomatic(false)
        if !playing { clear() }
    }

    private func discardImage(changingMode:Bool = false) {
        generation += 1
        blockedSince = nil
        next = nil
        firstFrame = false
        caption = ""
        if previewImage != nil { previewImage = nil }
        if changingMode { controller?.canStartPictureInPictureAutomaticallyFromInline = false }
        else { updateAutomatic() }
        if #available(iOS 17, *) { layer.sampleBufferRenderer.flush(removingDisplayedImage:true) }
        else { layer.flushAndRemoveImage() }
    }

    // After a window hand-off AVKit can front its original scene when the
    // owner saves. Keep the retiring controller separate from any new session
    // and wait for the actual stop before focusing the saved report.
    func clearForReport(_ finished:@escaping ()->Void) {
        guard let pip = controller, pip.isPictureInPictureActive else { clear(); return }
        controller = nil
        reportStop = (pip,finished)
        clear()
        pip.stopPictureInPicture()
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self, weak pip] in
            guard let self, let pip, self.reportStop?.controller === pip else { return }
            self.releaseReportController(pip)
        }
    }

    private func releaseReportController(_ pip:AVPictureInPictureController) {
        reportStop = nil
        pip.delegate = nil
        pip.contentSource = nil
    }

    func clear() {
        visible = false
        backgroundWindow = nil
        restoredPlayback = false
        finishRestore(false)
        observations.removeAll()
        automatic = false
        controller?.delegate = nil
        controller?.stopPictureInPicture()
        controller?.contentSource = nil
        controller = nil
        releaseAudio()
        discardImage()
        layer.removeFromSuperlayer()
        layer = AVSampleBufferDisplayLayer()
        session = nil
        origin = nil
        current = nil
        paused = false
        state = .idle
        width = 800
        frames = 0
        replaced = 0
        blocked = 0
    }

    func present(_ snapshot: WorkoutDisplaySnapshot) {
        guard snapshot.session == session, needsUpdates else { return }
        // A mode or field change can remove a heart reading, even while
        // playback is paused. Invalidate queued and displayed pixels together.
        let changed = current.map { $0.overlay.expanded != snapshot.overlay.expanded ||
            ($0.includesHeart && !snapshot.includesHeart) } ?? false
        if changed { discardImage(changingMode:true) }
        current = snapshot
        if !paused || changed { submit(snapshot) }
    }

    private func submit(_ value: WorkoutDisplaySnapshot) {
        if rendering {
            // A queued snapshot uses the latest size and playback state when
            // drawing starts. Repeated AVKit resize requests need only one slot.
            if next == value { return }
            if next != nil {
                replaced += 1
                trace("replaced \(value.monotonic)")
            }
            next = value
            return
        }
        rendering = true
        let ticket = generation
        let label = paused ? loc("pipPaused") : nil
        let width = self.width
        worker.async { [renderer, weak self] in
            let frame = renderer.frame(value, width: width, paused: label)
            DispatchQueue.main.async {
                guard let self else { return }
                self.rendering = false
                if self.generation == ticket, self.session == value.session, self.paused == (label != nil) {
                    if let frame {
                        // AVKit can resize away and back before this draw ends.
                        // Only coalesce an identical frame after a successful enqueue.
                        if self.enqueue(frame, value:value, width:width),
                           self.width == width, self.next == value, self.generation == ticket,
                           self.paused == (label != nil) {
                            self.next = nil
                        }
                    } else { self.renderFailed() }
                }
                if let pending = self.next {
                    self.next = nil
                    self.submit(pending)
                }
            }
        }
    }

    private func renderFailed() {
        // Never leave an old reading or its spoken label in a failed preview.
        // A new frame may make it possible to retry, but cannot start PiP.
        discardImage()
        paused = false
        fail()
    }

    private func backPressure() {
        blocked += 1
        trace("blocked \(ProcessInfo.processInfo.systemUptime)")
        guard state != .suspended, !paused else { blockedSince = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        if let blockedSince {
            if now - blockedSince >= 5 { renderFailed() }
        } else { blockedSince = now }
    }

    private func enqueue(_ sample: CMSampleBuffer, value: WorkoutDisplaySnapshot, width: Int) -> Bool {
        if #available(iOS 17, *) {
            let output = layer.sampleBufferRenderer
            if output.status == .failed || output.requiresFlushToResumeDecoding { output.flush() }
            guard output.isReadyForMoreMediaData else { backPressure(); return false }
            output.enqueue(sample)
        } else {
            if layer.status == .failed || layer.requiresFlushToResumeDecoding { layer.flush() }
            guard layer.isReadyForMoreMediaData else { backPressure(); return false }
            layer.enqueue(sample)
        }
        blockedSince = nil
        if let previewWindow,previewWindow == origin,let pixels = CMSampleBufferGetImageBuffer(sample) {
            var image:CGImage?
            if VTCreateCGImageFromCVPixelBuffer(pixels,options:nil,imageOut:&image) == noErr,let image {
                previewImage = image
            }
        }
        let spoken = value.spoken
        if caption != spoken { caption = spoken }
        frames += 1
        if !firstFrame {
            firstFrame = true
            controller?.invalidatePlaybackState()
            updateAutomatic()
        }
        readiness()
        trace("frame \(value.monotonic) pts=\(CMSampleBufferGetPresentationTimeStamp(sample).seconds) width=\(width) paused=\(paused) expanded=\(value.overlay.expanded)")
        return true
    }

    private func readiness() {
        guard !playing, state != .failed, let controller else { return }
        if firstFrame && controller.isPictureInPicturePossible {
            if state != .ready { state = .ready }
        } else if state == .ready { state = .unavailable }
    }

    private var sentStart = false
    private func attemptStart() {
        guard audioActive, let controller, !sentStart, state == .starting, controller.isPictureInPicturePossible else { return }
        sentStart = true
        controller.startPictureInPicture()
    }

    func start() {
        guard let controller, canRequest else { return }
        backgroundWindow = nil
        disabledSession = nil
        requestedStop = false
        restoredPlayback = false
        closedSession = nil
        state = .starting
        trace("start")
        sentStart = false
        prepareAudio()
        attemptStart()
        let key = request
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak controller] in
            guard let self, self.request == key, controller === self.controller, self.state == .starting else { return }
            self.fail()
        }
    }

    private func prepareAudio() {
        guard request == nil else { return }
        let key = UUID()
        request = key
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                               object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] notice in
            guard let type = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  type == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in if self?.request == key { self?.fail() } }
        }
        audioQueue.async { [audio, weak self] in
            let ready = audio.activate()
            DispatchQueue.main.async {
                guard let self, self.request == key else { return }
                guard ready else { self.fail(); return }
                self.audioActive = true
                self.updateAutomatic()
                self.attemptStart()
            }
        }
    }

    private func releaseAudio() {
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        guard request != nil else { return }
        request = nil
        audioActive = false
        audioQueue.async { [audio] in audio.release() }
    }

    func didEnterBackground(in window:UUID) {
        if origin == window && playing { backgroundWindow = window }
    }

    // Opening the app icon bypasses AVKit's restore callback. Once the
    // original dashboard is visible, retire the overlay but keep automatic
    // PiP armed for the next departure. An explicit close still opts out.
    func returnToDashboard(in window:UUID) {
        guard window == backgroundWindow, origin == window, visible, canDisplayData,
              pendingRestore == nil, !restoredPlayback, !requestedStop,
              state == .active || state == .suspended else { return }
        backgroundWindow = nil
        trace("inlineReturn")
        requestedStop = true
        state = .stopping
        updateAutomatic()
        controller?.stopPictureInPicture()
    }

    func stop() {
        guard playing else { return }
        disabledSession = session
        requestedStop = true
        updateAutomatic()
        if state == .starting && !sentStart {
            releaseAudio()
            state = .preparing
            readiness()
            return
        }
        state = .stopping
        controller?.stopPictureInPicture()
    }

    private func fail() {
        trace("failure")
        let needsStop = playing
        state = .failed
        updateAutomatic()
        if needsStop { controller?.stopPictureInPicture() }
        releaseAudio()
        finishRestore(false)
        if !visible { clear() }
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ pip:AVPictureInPictureController) {
        guard pip === controller,!playing,pip.canStartPictureInPictureAutomaticallyFromInline,
              canDisplayData,visible,automatic,session != disabledSession else { return }
        // AVKit initiated the transition. Do not send a second start request.
        backgroundWindow = origin
        sentStart = true
        requestedStop = false
        restoredPlayback = false
        closedSession = nil
        state = .starting
        trace("automaticStart")
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pip: AVPictureInPictureController) {
        guard pip === controller, state == .starting else { pip.stopPictureInPicture(); return }
        state = .active
        trace("started")
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        guard pip === controller else { return }
        trace("failed code=\((error as NSError).code)")
        fail()
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ pip: AVPictureInPictureController) {
        if pip === controller { backgroundWindow = nil }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pip: AVPictureInPictureController) {
        if let pending = reportStop, pending.controller === pip {
            releaseReportController(pip)
            DispatchQueue.main.async { pending.finished() }
            return
        }
        guard pip === controller else { return }
        backgroundWindow = nil
        stops += 1
        trace(requestedStop ? "stop" : "systemStop")
        if !requestedStop && !restoredPlayback && pendingRestore == nil && state != .failed {
            closedSession = session
            disabledSession = session
        }
        // AVKit can bring its original scene above the new owner *after*
        // the dashboard acknowledged restoration. Only refocus after a real
        // restore, never on close, failure, pre-emption or device lock.
        let refocus = restoredPlayback && !requestedStop && canDisplayData && state != .failed
        restoredPlayback = false
        if refocus, visible, let session, let origin { restoreTransitionEnded?(session,origin) }
        paused = false
        width = 800
        if !visible { clear(); return }
        if state != .failed { state = .preparing; readiness() }
        updateAutomatic()
        if let current { submit(current) }
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        guard canDisplayData, pip === controller, let session, let origin, let restore else { done(false); return }
        // AVKit also asks to restore after stopPictureInPicture(). The
        // dashboard that requested this stop is already on screen. Routing
        // it again would dismiss editors and repeat the foreground transition.
        if requestedStop && state == .stopping && visible {
            trace("alreadyInline")
            done(true)
            return
        }
        finishRestore(false)
        let key = UUID()
        route = key
        pendingRestore = done
        trace("restore")
        restore(session, origin)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.route == key { self?.finishRestore(false) }
        }
    }

    func restored(session id: UUID) {
        guard session == id, pendingRestore != nil else { return }
        finishRestore(true)
    }

    private func finishRestore(_ success: Bool) {
        let callback = pendingRestore
        pendingRestore = nil
        route = nil
        if callback != nil {
            if success {
                restoredPlayback = true
                restores += 1
            }
            trace(success ? "restoreVisible" : "restoreCancelled")
            restoreEnded?()
        }
        callback?(success)
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pip: AVPictureInPictureController) -> CMTimeRange {
        guard pip === controller, firstFrame else { return .invalid }
        return CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pip: AVPictureInPictureController) -> Bool {
        pip !== controller || paused
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController, setPlaying playing: Bool) {
        guard canDisplayData, pip === controller, paused == playing else { return }
        paused = !playing
        trace(playing ? "play" : "pause")
        pip.invalidatePlaybackState()
        if let current { submit(current) }
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        guard pip === controller, newRenderSize.width > 0, Int(newRenderSize.width) != width else { return }
        width = Int(newRenderSize.width)
        if let current, !paused { submit(current) }
    }

    func pictureInPictureController(_ pip: AVPictureInPictureController, skipByInterval interval: CMTime,
                                    completion: @escaping () -> Void) {
        if pip === controller { trace("skip") }
        completion()
    }
}

private final class PreviewSurface: UIView {
    weak var model:TrainingModel?
    var target:(session:UUID,window:UUID)?
    private var scheduled = false
    var automatic = false

    // SwiftUI can build the remaining scene before it has a UIWindow. Recheck
    // when attached, and after AVKit finishes retiring the previous layer.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        attachIfNeeded()
    }
    func attachIfNeeded() {
        guard !scheduled,window != nil,let model,let target,
              model.display.layer.superlayer !== layer || model.display.session != target.session ||
                model.display.origin != target.window else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            guard self.window != nil,let model = self.model,let target = self.target,
                  model.inUse,model.owner == target.window,model.displayID == target.session else { return }
            model.display.attach(to:self,session:target.session,window:target.window)
            model.display.setAutomatic(self.automatic)
            // A running system window already has a live layer. Moving it to a
            // new host must not queue the previous reading ahead of the next tick.
            if !model.display.playing { model.updateDisplay() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layer = model?.display.layer, layer.superlayer === self.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = bounds
        CATransaction.commit()
    }
}

private struct DisplaySurface: UIViewRepresentable {
    let model:TrainingModel
    let session: UUID
    let window: UUID
    let automatic:Bool
    func makeUIView(context: Context) -> PreviewSurface {
        PreviewSurface()
    }
    func updateUIView(_ uiView: PreviewSurface, context: Context) {
        uiView.model = model
        uiView.target = (session,window)
        uiView.automatic = automatic
        if model.display.layer.superlayer === uiView.layer && model.owner == window {
            model.display.setAutomatic(automatic)
        }
        if model.owner == window { model.display.updateAppearance(context.environment.colorScheme == .dark) }
        uiView.attachIfNeeded()
    }
    static func dismantleUIView(_ uiView: PreviewSurface, coordinator: ()) {
        let display = uiView.model?.display
        uiView.target = nil
        uiView.model = nil
        DispatchQueue.main.async { display?.detach(uiView) }
    }
}

struct PictureAction:View {
    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.scenePhase) private var phase
    @ObservedObject var display:PictureInPictureCoordinator
    let window:UUID
    let selected:Bool
    let iconOnly:Bool
    @State private var open = false

    var body:some View {
        let owns = selected && model.inUse && model.owner == window
        let foreground = owns && phase == .active && (display.state == .active || display.state == .suspended)
        let recording = model.recorder?.running == true && model.connected && model.review == nil &&
            model.recorder?.workout.waitingForChoice == false
        Button {
            display.preview(!open,in:window)
            open.toggle()
        } label: {
            HStack(spacing:5) {
                if owns && (open || display.playing || (recording && AVPictureInPictureController.isPictureInPictureSupported())) {
                    DisplaySurface(model:model,session:model.displayID,window:window,automatic:recording)
                        .frame(width:30,height:22)
                        .clipShape(RoundedRectangle(cornerRadius:4))
                        .overlay { RoundedRectangle(cornerRadius:4).stroke(lineWidth:1.5) }
                        .overlay(alignment:.bottomTrailing) {
                            RoundedRectangle(cornerRadius:2).frame(width:14,height:10)
                                .background(.background,in:RoundedRectangle(cornerRadius:2))
                                .offset(x:3,y:2)
                        }
                        .accessibilityHidden(true)
                } else { Image(systemName:"pip").frame(width:30,height:22) }
                if !iconOnly {
                    ViewThatFits(in:.horizontal) {
                        Text("pip").fixedSize()
                        Text(verbatim:"PiP").lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
            }
            .frame(minWidth:iconOnly ? 32 : nil,maxWidth:iconOnly ? nil : .infinity,minHeight:44)
        }
        .accessibilityLabel(Text("pip"))
        .accessibilityIdentifier("pipToggle")
        .accessibilityValue(display.buttonStatus + model.displayTestStatus)
        .popover(isPresented:$open) {
            if #available(iOS 16.4,*) {
                bubble.presentationCompactAdaptation(.popover)
            } else {
                bubble.presentationDetents([.medium,.large])
            }
        }
        .onChange(of:open) { if !$0 { display.preview(false,in:window) } }
        .onChange(of:phase) { if $0 == .background && owns { display.didEnterBackground(in:window) } }
        .task(id:foreground) { @MainActor in
            guard foreground else { return }
            // Give an in-flight AVKit restoration priority. SwiftUI cancels
            // this task if the scene loses focus or the owner changes.
            do { try await Task.sleep(nanoseconds:250_000_000) } catch { return }
            guard !Task.isCancelled, model.owner == window, model.displayID == display.session else { return }
            display.returnToDashboard(in:window)
        }
        .onDisappear { if open { display.preview(false,in:window) } }
        .onChange(of:display.state) { if $0 == .active { open = false } }
        .onChange(of:owns) { if !$0 { open = false } }
        .onChange(of:model.displayID) { _ in open = false }
        .onChange(of:model.restoreWindow) { if $0 == window { open = false } }
    }

    private var bubble:some View {
        let panel = PictureInPicturePanel(display:display,close:{ open = false })
            .padding(14)
        // At the largest text sizes both the mode picker and the action
        // wrap. Let the popover grow around the taller expanded preview.
        // A short window can still scroll the entire panel.
        let largeControls = type >= .accessibility3 && widthClass == .regular
        let height: CGFloat? = type.isAccessibilitySize ? (largeControls ? 720 : 480) : nil
        return ViewThatFits(in:.vertical) {
            panel.fixedSize(horizontal:false,vertical:true)
            ScrollView { panel }
        }.frame(idealWidth:largeControls ? 376 : 306, maxWidth:largeControls ? 392 : 320,
                idealHeight:height)
    }
}

private struct PictureInPicturePanel: View {
    @EnvironmentObject private var model: TrainingModel
    @ObservedObject var display: PictureInPictureCoordinator
    let close:() -> Void

    private func pageButtons(stacked:Bool) -> some View {
        ForEach(DisplayPage.allCases,id:\.self) { page in
            let selected = model.displayOptions.selected == page
            Button {
                model.displayOptions = DisplayOptions(selected:page)
            } label: {
                Text(LocalizedStringKey(page.rawValue))
                    .fixedSize(horizontal:!stacked,vertical:true)
                    .frame(minWidth:44,maxWidth:.infinity,minHeight:36)
            }
            .buttonStyle(.bordered)
            .tint(selected ? .accentColor : .secondary)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("pip-page-"+page.rawValue)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:6) { pageButtons(stacked:false) }
                    VStack(spacing:6) { pageButtons(stacked:true) }
                }
                Button(action:close) {
                    Image(systemName:"xmark.circle.fill").font(.title2)
                        .frame(width:44,height:44)
                }.foregroundStyle(.secondary).accessibilityLabel(Text("cancel"))
                    .accessibilityIdentifier("pip-dismiss")
            }
            Color(uiColor:.secondarySystemGroupedBackground)
                .aspectRatio(model.displayOptions.selected.aspect,contentMode:.fit)
                .overlay {
                    if let frame = display.previewImage {
                        Image(decorative:frame,scale:1).resizable().scaledToFit()
                    } else { ProgressView() }
                }
                .clipShape(RoundedRectangle(cornerRadius:12))
                .accessibilityElement().accessibilityLabel(display.spokenCaption)
                .accessibilityIdentifier("pipPreview")
            Button {
                if display.playing { display.stop(); close() } else { display.start() }
            } label: {
                Label(display.playing ? LocalizedStringKey("pipStop") : LocalizedStringKey("pipStart"),
                      systemImage: display.playing ? "pip.exit" : "pip.enter")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!((model.connected && display.canRequest) || display.state == .active || display.state == .suspended))
            .accessibilityIdentifier("pipStart")
            .accessibilityValue(display.buttonStatus + model.displayTestStatus)
            if !model.connected {
                Text("disconnected").foregroundStyle(.secondary)
            } else if display.state == .unavailable || display.state == .failed || display.state == .suspended {
                Text(display.state == .unavailable ? "pipOff" : "pipFailure").foregroundStyle(.secondary)
                    .accessibilityIdentifier("pip-unavailable")
            } else if display.closedSession == model.displayID && !display.playing {
                Text("pipClosed").foregroundStyle(.secondary).accessibilityIdentifier("pip-closed")
            }
        }
    }
}
