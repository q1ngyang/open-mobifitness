import AVKit
import AVFoundation
import os
import XCTest
@testable import OpenMOBI

final class DisplayTests: XCTestCase {
    func testTwoViewsAndLegacyPrivacyMigration() throws {
        XCTAssertEqual(DisplayPage.allCases,[.live,.liveMore])
        for old in ["pipStage","pipSession","pipLive","pipLiveMore"] {
            var prefs = PersonalSettings()
            prefs.metrics["compact.BIKE"] = ["heart_rate"]
            prefs.metrics["expanded.BIKE"] = ["speed","heart_rate","cadence"]
            let data = try JSONEncoder().encode(prefs)
            var values = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
            values["displays"] = ["BIKE":["selected":old,"rotate":true,"hideHeart":true]]
            let migrated = try JSONDecoder().decode(PersonalSettings.self,from:JSONSerialization.data(withJSONObject:values))
            XCTAssertEqual(migrated.displays["BIKE"]?.selected,old == "pipLive" ? .live : .liveMore)
            XCTAssertEqual(migrated.metrics["compact.BIKE"],["duration","resistance"])
            XCTAssertEqual(migrated.metrics["expanded.BIKE"],["speed","cadence"])
            var edited = migrated
            edited.metrics["compact.BIKE"] = ["heart_rate","speed"]
            let restored = try PortablePreferences.decode(PortablePreferences.encode(edited))
            XCTAssertEqual(restored.metrics,edited.metrics)
            XCTAssertEqual(restored.displays,edited.displays)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(DisplayOptions.self,from:Data(#"{"selected":"unknown"}"#.utf8)))
    }

    private func snapshot(expanded:Bool = true,connected:Bool = true) -> WorkoutDisplaySnapshot {
        var settings = PersonalSettings()
        settings.metrics["expanded.BIKE"] = ["cadence","resistance","heart_rate","power"]
        return .make(id: UUID(), now: 12, date: Date(), recorder: nil,
              live: Reading(cadence: 0, resistance: 0, heart: 105, watts: 10, estimated: true),
              machine: "BIKE", connected: connected, demo: true, reviewing: false, feedback: nil,
              options: DisplayOptions(selected:expanded ? .liveMore : .live),settings:settings, localize: { $0 })
    }

    func testPrivacyAndStaleValues() {
        let live = snapshot()
        XCTAssertEqual(live.tiles.map(\.value), ["0.0 rpm", "0", "105 bpm", "≈10 W"])
        XCTAssertEqual(live.status, "demoShort · pipMonitor")
        XCTAssertEqual(snapshot(expanded:false).tiles.map(\.value),["0.0 rpm","105 bpm"])
        XCTAssertTrue(snapshot(connected: false).tiles.allSatisfy { $0.value == "—" })
    }

    func testExpandedLiveMatchesAndroidAndUsesBothPalettes() throws {
        var workout = Workout(device:"Local",machine:"ELLIPTICAL",family:"DEMO",staged:true)
        workout.program = Program(title:"Workout",machine:"ELLIPTICAL",stages:[Stage(target:120,percent:25)])
        workout.position = StageProgress()
        workout.elapsed = 30_000
        workout.distance = 2500
        workout.calories = 12
        let renderer = WorkoutFrameRenderer()
        for dark in [true,false] {
            let view = WorkoutDisplaySnapshot.make(id:workout.id,now:30,date:Date(),recorder:Recorder(workout),
                    live:Reading(cadence:63,resistance:6,speed:2,heart:124,watts:90),machine:"ELLIPTICAL",
                    connected:true,demo:true,reviewing:false,feedback:nil,options:DisplayOptions(selected:.liveMore),scale:.demo,automatic:true,dark:dark,localize:{ $0 })
            XCTAssertEqual(view.tiles.map(\.label),["distance","calories","cadence","heart_rate","power","speed"].map { label($0) })
            XCTAssertEqual(view.tiles.map(\.value),["2.50 km","12.0 kcal","63.0 rpm","124 bpm","90 W","7.2 km/h"])
            XCTAssertEqual(view.overlay.progress,0.25)
            XCTAssertEqual(view.overlay.elapsed?.value,"00:30")
            XCTAssertEqual(view.overlay.level?.value,"6 · 25%")
            XCTAssertEqual(view.overlay.level?.suffix,"· 25%")
            XCTAssertEqual(view.tiles.first?.suffix,"km")
            let sample = try XCTUnwrap(renderer.frame(view,width:335,paused:nil))
            let image = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            CVPixelBufferLockBaseAddress(image,.readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image,.readOnly) }
            let data = try XCTUnwrap(CVPixelBufferGetBaseAddress(image)).assumingMemoryBound(to:UInt8.self)
            // Sample inside the opaque surface, clear of its antialiased edges.
            let background = data.advanced(by:6*CVPixelBufferGetBytesPerRow(image)+6*4)
            XCTAssertEqual(background[0],dark ? 0x29 : 0xff,accuracy:2)
            XCTAssertEqual(background[1],dark ? 0x21 : 0xff,accuracy:2)
            XCTAssertEqual(background[2],dark ? 0x1c : 0xff,accuracy:2)
            XCTAssertEqual(background[3],255)
            let stride = CVPixelBufferGetBytesPerRow(image)
            for y in [251,359,467] {
                for x in [34,412] {
                    XCTAssertTrue((y..<(y+32)).contains { row in
                        (x..<(x+344)).contains { column in
                            let g = data[row*640/800*stride+column*640/800*4+1]
                            return dark ? g > 200 : g < 75
                        }
                    })
                }
            }
        }
    }

    func testRendererUsesHostTimeAndAdaptsSize() throws {
        let renderer = WorkoutFrameRenderer()
        var previous: CMTime = .zero
        for size in [240, 900, 1500, 380, 1280, 335, 467, 335, 335] {
            let expanded = size != 335
            let sample = try XCTUnwrap(renderer.frame(snapshot(expanded:expanded), width: size, paused: "Display paused"))
            let image = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            XCTAssertEqual(CVPixelBufferGetWidth(image) * (expanded ? 3 : 2), CVPixelBufferGetHeight(image) * 4)
            XCTAssertTrue((640...1280).contains(CVPixelBufferGetWidth(image)))
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            XCTAssertGreaterThan(pts, previous)
            previous = pts
        }
    }
}

extension DisplayTests {
    func testScreenSizePreferencesPrivacyAndSource() {
        var settings = PersonalSettings()
        settings.imperial = true
        settings.metrics = ["compact.BIKE":["speed","heart_rate"],"expanded.BIKE":["power","duration","resistance","heart_rate"]]
        var session = Workout(device:"Private device",machine:"BIKE",family:"V1",staged:false)
        session.startedName = "Private profile"
        session.calories = 0
        session.estimatedCalories = true
        session.distance = 1000
        session.estimatedDistance = true
        let recorder = Recorder(session)
        func frame(_ page:DisplayPage,connected:Bool = true) -> WorkoutDisplaySnapshot {
            .make(id:session.id,now:19,date:Date(),recorder:recorder,
                  live:Reading(cadence:54,resistance:14,speed:3,heart:117,watts:0),machine:"BIKE",
                  connected:connected,demo:false,reviewing:false,
                  feedback:Feedback(target:9,readable:false,sentAt:0),options:DisplayOptions(selected:page),settings:settings,localize:{ $0 })
        }
        let active = frame(.live)
        XCTAssertTrue(active.tiles[0].value.hasSuffix(" mph"))
        XCTAssertEqual(active.tiles[1].value,"117 bpm")
        let expanded = frame(.liveMore)
        XCTAssertEqual(expanded.tiles.map(\.value),["0 W","00:00","—","117 bpm"])
        XCTAssertTrue(active.spoken.contains(" mph"))
        XCTAssertFalse(active.spoken.contains("0 W"))
        XCTAssertTrue(expanded.spoken.contains("0 W"))
        XCTAssertTrue(active.status.contains("writeOnly"))
        XCTAssertFalse(active.spoken.contains("Private"))
        XCTAssertTrue(frame(.live,connected:false).tiles.allSatisfy { $0.value == "—" })
        settings.metrics["expanded.BIKE"] = ["duration","distance","calories"]
        let totals = frame(.liveMore)
        XCTAssertTrue(totals.tiles[1].value.hasPrefix("≈") && totals.tiles[1].value.hasSuffix(" mi"))
        XCTAssertTrue(totals.tiles[2].value.hasPrefix("≈"))
        XCTAssertFalse(totals.spoken.contains("117 bpm"))
    }

    func testEveryLivePageHasUsableSelectionWithoutRecording() {
        for machine in machines {
            let live = WorkoutDisplaySnapshot.make(id:UUID(),now:1,date:Date(),recorder:nil,live:Reading(heart:0),
                machine:machine,connected:true,demo:false,reviewing:false,feedback:nil,options:DisplayOptions(),localize:{ $0 })
            XCTAssertFalse(live.tiles.isEmpty)
            XCTAssertLessThanOrEqual(live.tiles.count,2)
            XCTAssertTrue(live.tiles.allSatisfy { $0.value == "—" })
        }
    }
}

extension DisplayTests {
    func testControlOnlyHonorsAndroidCustomOrderAndPlaceholders() {
        let fields = ["cadence","heart_rate","power","speed","distance","calories"]
        for count in [2,3,4,6] {
            var custom = PersonalSettings()
            custom.metrics["compact.ELLIPTICAL"] = Array(fields.prefix(2))
            custom.metrics["expanded.ELLIPTICAL"] = Array(fields.prefix(count))
            let live = WorkoutDisplaySnapshot.make(id:UUID(),now:6,date:Date(),recorder:nil,
                live:Reading(cadence:65,heart:112,watts:42),machine:"ELLIPTICAL",connected:true,demo:true,
                reviewing:false,feedback:nil,options:DisplayOptions(selected:.liveMore),
                settings:custom,localize:{ $0 })
            XCTAssertEqual(live.tiles.map(\.label),fields.prefix(count).map { label($0) })
            XCTAssertNil(live.overlay.elapsed)
            if count == 6 {
                XCTAssertEqual(live.tiles.suffix(2).map(\.number),["—","—"])
                XCTAssertEqual(live.tiles.suffix(2).map(\.suffix),["km","kcal"])
            }
        }
    }

    func testStageUsesTheActualGridIncludingZeroAndOffStepEnd() throws {
        let scale = try XCTUnwrap(ResistanceScale(minimum:0,maximum:11,increment:2))
        var session = Workout(device:"Demo",machine:"BIKE",family:"FTMS",staged:true)
        session.program = Program(title:"Interval",machine:"BIKE",stages:[Stage(target:120,percent:50)])
        session.position = StageProgress()
        session.elapsed = 10_000
        func live(_ readable:Bool,level:Double?) -> WorkoutDisplaySnapshot {
            .make(id:session.id,now:10,date:Date(),recorder:Recorder(session),
                  live:Reading(resistance:level),machine:"BIKE",connected:true,demo:false,reviewing:false,
                  feedback:nil,options:DisplayOptions(),scale:scale,automatic:true,
                  reportsLevel:readable,localize:{ $0 })
        }
        let reported = live(true,level:0)
        XCTAssertEqual(reported.tiles.map(\.value),["00:10","0 · 0%"])
        XCTAssertFalse(reported.details.contains("actual"))
        XCTAssertTrue(reported.spoken.contains(label("stage_format",1,1)))
        XCTAssertTrue(reported.spoken.contains(label("minutes_seconds",1,50)))
        session.elapsed = 10_999
        XCTAssertEqual(session.liveRemaining,label("minutes_seconds",1,50))
        session.elapsed = 11_000
        XCTAssertEqual(session.liveRemaining,label("minutes_seconds",1,49))
        let unreported = live(false,level:6)
        XCTAssertTrue(unreported.status.contains("levelWriteOnly"))
        XCTAssertFalse(unreported.details.contains("actual"))
        XCTAssertEqual(unreported.tiles.last?.value,"—")
        XCTAssertEqual(live(true,level:nil).tiles.last?.value,"—")
        XCTAssertEqual(live(true,level:nil).tiles.last?.suffix,"")
        XCTAssertEqual(reported.tiles.last?.suffix,"· 0%")
        session.elapsed = 3_600_000
        XCTAssertEqual(live(true,level:0).tiles.first?.value,"01:00:00")
        for (percent,target) in [(0,"0 · 0%"),(50,"6 · 55%"),(100,"10 · 91%")] {
            var workout = Workout(device:"Demo",machine:"BIKE",family:"FTMS",staged:true)
            workout.program = Program(title:"Interval",machine:"BIKE",stages:[Stage(target:45,percent:percent)])
            workout.position = StageProgress()
            let view = WorkoutDisplaySnapshot.make(id:workout.id,now:33,date:Date(),recorder:Recorder(workout),
                live:Reading(resistance:0),machine:"BIKE",connected:true,demo:false,reviewing:false,feedback:nil,
                options:DisplayOptions(),scale:scale,automatic:true,localize:{ $0 })
            XCTAssertEqual(view.tiles.last?.value,"0 · 0%")
            XCTAssertEqual(number(scale.target(percent))+" · \(scale.percent(scale.target(percent)))%",target)
            XCTAssertTrue(view.status.contains(label("overlay_auto")))
            let manual = WorkoutDisplaySnapshot.make(id:workout.id,now:34,date:Date(),recorder:Recorder(workout),
                live:Reading(resistance:0),machine:"BIKE",connected:true,demo:false,reviewing:false,feedback:nil,
                options:DisplayOptions(),scale:scale,automatic:false,localize:{ $0 })
            XCTAssertEqual(manual.tiles.last?.value,"0 · 0%")
            XCTAssertTrue(manual.status.contains(label("overlay_manual")))
        }
    }

    @MainActor func testBubbleMirrorsActualFrameAndAutomaticStartRespectsSystemClose() async throws {
        let view = UIView(frame:CGRect(x:0,y:0,width:30,height:22))
        let display = PictureInPictureCoordinator()
        let first = snapshot(expanded:false), window = UUID()
        defer { display.clear() }
        display.attach(to:view,session:first.session,window:window)
        display.preview(true,in:window)
        display.present(first)
        for _ in 0..<100 where display.previewImage == nil { try await Task.sleep(nanoseconds:20_000_000) }
        let frame = try XCTUnwrap(display.previewImage)
        XCTAssertEqual(frame.width,frame.height * 2)
        display.preview(false,in:window)
        XCTAssertNil(display.previewImage)
        XCTAssertFalse(display.playing)
        guard let pip = display.controller else {
            XCTAssertFalse(AVPictureInPictureController.isPictureInPictureSupported())
            return
        }
        XCTAssertFalse(pip.canStartPictureInPictureAutomaticallyFromInline)
        display.setAutomatic(true)
        for _ in 0..<100 where !pip.canStartPictureInPictureAutomaticallyFromInline {
            try await Task.sleep(nanoseconds:20_000_000)
        }
        XCTAssertTrue(pip.canStartPictureInPictureAutomaticallyFromInline)
        display.pictureInPictureControllerWillStartPictureInPicture(pip)
        XCTAssertEqual(display.state,.starting)
        display.pictureInPictureControllerDidStartPictureInPicture(pip)
        XCTAssertEqual(display.state,.active)
        display.returnToDashboard(in:UUID())
        XCTAssertEqual(display.state,.active)
        display.returnToDashboard(in:window)
        XCTAssertEqual(display.state,.stopping)
        display.restore = { _,_ in XCTFail("The dashboard is already visible") }
        var inline:Bool?
        display.pictureInPictureController(pip,restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:{ inline = $0 })
        XCTAssertEqual(inline,true)
        display.restore = nil
        display.pictureInPictureControllerDidStopPictureInPicture(pip)
        XCTAssertNil(display.closedSession)
        XCTAssertTrue(pip.canStartPictureInPictureAutomaticallyFromInline)
        display.pictureInPictureControllerWillStartPictureInPicture(pip)
        display.pictureInPictureControllerDidStartPictureInPicture(pip)
        display.pictureInPictureControllerWillStopPictureInPicture(pip)
        display.returnToDashboard(in:window)
        XCTAssertEqual(display.state,.active)
        display.pictureInPictureControllerDidStopPictureInPicture(pip)
        display.setAutomatic(true)
        XCTAssertEqual(display.closedSession,first.session)
        XCTAssertFalse(pip.canStartPictureInPictureAutomaticallyFromInline)
        XCTAssertFalse(display.playing)
        XCTAssertTrue(display.canRequest)
    }

    @MainActor func testMediaDelegatesAndObsoleteController() async throws {
        let view = UIView(frame:CGRect(x:0,y:0,width:400,height:225))
        let display = PictureInPictureCoordinator()
        let first = snapshot(), origin = UUID()
        display.attach(to:view,session:first.session,window:origin)
        defer { display.clear() }
        if !AVPictureInPictureController.isPictureInPictureSupported() {
            XCTAssertEqual(display.state,.unavailable)
            XCTAssertFalse(display.canRequest)
            XCTAssertNil(display.controller)
            return
        }
        let pip = try XCTUnwrap(display.controller)
        XCTAssertFalse(display.pictureInPictureControllerTimeRangeForPlayback(pip).isValid)
        display.present(first)
        for _ in 0..<100 where display.frames == 0 { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertTrue(display.pictureInPictureControllerTimeRangeForPlayback(pip).duration.isPositiveInfinity)
        XCTAssertTrue(display.caption.contains("105 bpm"))
        XCTAssertEqual(display.spokenCaption,display.caption)
        let original = display.frames
        for _ in 0..<3 {
            display.pictureInPictureController(pip,didTransitionToRenderSize:CMVideoDimensions(width:800,height:600))
        }
        try await Task.sleep(nanoseconds:100_000_000)
        XCTAssertEqual(display.frames,original)
        // Consecutive AVKit callbacks can request a new size, then return
        // to the in-flight size before the main queue receives its frame.
        for width: Int32 in [335,480,335] {
            display.pictureInPictureController(pip,didTransitionToRenderSize:CMVideoDimensions(width:width,height:190))
        }
        for _ in 0..<100 where display.frames == original { try await Task.sleep(nanoseconds:20_000_000) }
        try await Task.sleep(nanoseconds:100_000_000)
        XCTAssertEqual(display.frames,original+1)
        XCTAssertEqual(display.caption,first.spoken)
        display.pictureInPictureController(pip,didTransitionToRenderSize:CMVideoDimensions(width:800,height:600))
        for _ in 0..<100 where display.frames == original+1 { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertEqual(display.frames,original+2)
        XCTAssertEqual(display.caption,first.spoken)
        display.pictureInPictureController(pip,setPlaying:false)
        XCTAssertTrue(display.pictureInPictureControllerIsPlaybackPaused(pip))
        XCTAssertTrue(display.spokenCaption.hasPrefix(loc("pipPaused")))
        XCTAssertTrue(display.spokenCaption.hasSuffix(first.timestamp))
        var settings = PersonalSettings()
        settings.metrics["compact.BIKE"] = ["cadence","speed"]
        let redacted = WorkoutDisplaySnapshot.make(id:first.session,now:13,date:Date(),recorder:nil,
            live:Reading(heart:105),machine:"BIKE",connected:true,demo:true,reviewing:false,feedback:nil,
            options:DisplayOptions(),settings:settings,localize:{ $0 })
        display.present(redacted)
        XCTAssertTrue(display.spokenCaption.isEmpty)
        for _ in 0..<100 where display.caption.isEmpty { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertFalse(display.caption.isEmpty)
        XCTAssertFalse(display.caption.contains("105 bpm"))
        XCTAssertTrue(display.spokenCaption.hasPrefix(loc("pipPaused")))
        XCTAssertFalse(display.spokenCaption.contains("105 bpm"))
        var skips = 0
        display.pictureInPictureController(pip,skipByInterval:CMTime(value:30,timescale:1)) { skips += 1 }
        XCTAssertEqual(skips,1)
        XCTAssertTrue(display.paused)
        display.pictureInPictureController(pip,setPlaying:true)
        XCTAssertFalse(display.paused)
        XCTAssertEqual(display.spokenCaption,display.caption)
        var replies = [Bool]()
        let replacement = UUID()
        let otherView = UIView()
        display.attach(to:otherView,session:first.session,window:replacement)
        display.detach(view)
        XCTAssertTrue(display.layer.superlayer === otherView.layer)
        XCTAssertTrue(display.controller === pip)
        display.restore = { session,window in
            XCTAssertEqual(session,first.session)
            XCTAssertEqual(window,replacement)
        }
        var focused = [UUID]()
        display.restoreTransitionEnded = { session,window in
            XCTAssertEqual(session,first.session)
            focused.append(window)
        }
        display.pictureInPictureController(pip,restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:{ replies.append($0) })
        display.restored(session:UUID())
        XCTAssertTrue(replies.isEmpty)
        display.restored(session:first.session)
        display.restored(session:first.session)
        XCTAssertEqual(replies,[true])
        XCTAssertTrue(focused.isEmpty)
        display.pictureInPictureControllerDidStopPictureInPicture(pip)
        XCTAssertEqual(focused,[replacement])
        display.pictureInPictureController(pip,restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:{ replies.append($0) })
        display.clear()
        display.attach(to:view,session:UUID(),window:UUID())
        display.pictureInPictureControllerDidStopPictureInPicture(pip)
        XCTAssertEqual(focused,[replacement])
        display.pictureInPictureController(pip,setPlaying:false)
        display.pictureInPictureController(pip,restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:{ replies.append($0) })
        display.present(first)
        XCTAssertEqual(replies,[true,false,false])
        XCTAssertTrue(display.caption.isEmpty)
        XCTAssertFalse(display.paused)
        XCTAssertFalse(display.pictureInPictureControllerTimeRangeForPlayback(pip).isValid)
    }
}

extension DisplayTests {
    private final class LoseSecondFrame:WorkoutFrameRendering, @unchecked Sendable {
        // All calls run on the dedicated serial frame queue.
        private var attempts = 0
        private let renderer = WorkoutFrameRenderer()
        func frame(_ snapshot: WorkoutDisplaySnapshot, width: Int, paused: String?) -> CMSampleBuffer? {
            attempts += 1
            return attempts == 2 ? nil : renderer.frame(snapshot,width:width,paused:paused)
        }
    }

    @MainActor func testFrameFailureRemovesStaleReadingAndRetryIsExplicit() async throws {
        let view = UIView(frame:CGRect(x:0,y:0,width:400,height:225))
        let display = PictureInPictureCoordinator(renderer:LoseSecondFrame())
        let first = snapshot()
        display.attach(to:view,session:first.session,window:UUID())
        defer { display.clear() }
        display.present(first)
        for _ in 0..<100 where display.frames == 0 { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertTrue(display.caption.contains("105 bpm"))
        display.present(first)
        for _ in 0..<100 where display.state != .failed { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertTrue(display.caption.isEmpty)
        XCTAssertEqual(display.state,.failed)
        XCTAssertFalse(display.canRequest)
        XCTAssertEqual(display.session,first.session)
        display.start()
        XCTAssertFalse(display.playing)
        let fresh = WorkoutDisplaySnapshot.make(id:first.session,now:20,date:Date(),recorder:nil,
            live:nil,machine:"BIKE",connected:false,demo:true,reviewing:false,feedback:nil,
            options:DisplayOptions(),localize:{ $0 })
        display.present(fresh)
        for _ in 0..<100 where display.frames < 2 { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertEqual(display.frames,2)
        XCTAssertFalse(display.caption.isEmpty)
        XCTAssertFalse(display.caption.contains("105 bpm"))
        XCTAssertFalse(display.playing)
        XCTAssertEqual(display.session,first.session)
        XCTAssertEqual(display.canRequest,display.controller != nil)
    }

    @MainActor func testAVKitFailureAndAudioInterruptionDoNotReopenDisplay() async throws {
        let view = UIView(frame:CGRect(x:0,y:0,width:400,height:225))
        let display = PictureInPictureCoordinator()
        let first = snapshot(), origin = UUID()
        display.attach(to:view,session:first.session,window:origin)
        defer { display.clear() }
        display.present(first)
        for _ in 0..<100 where display.frames == 0 { try await Task.sleep(nanoseconds:20_000_000) }
        guard let pip = display.controller else {
            XCTAssertEqual(display.state,.unavailable)
            XCTAssertFalse(AVPictureInPictureController.isPictureInPictureSupported())
            return
        }
        XCTAssertTrue(display.canRequest)
        display.start()
        XCTAssertEqual(display.buttonStatus,loc("pipStarting"))
        display.pictureInPictureController(pip,failedToStartPictureInPictureWithError:CocoaError(.userCancelled))
        XCTAssertEqual(display.state,.failed)
        XCTAssertEqual(display.buttonStatus,loc("pipFailure"))
        XCTAssertTrue(display.canRequest)
        display.start()
        XCTAssertEqual(display.state,.starting)
        func interrupt(_ type:AVAudioSession.InterruptionType) {
            NotificationCenter.default.post(name:AVAudioSession.interruptionNotification,object:AVAudioSession.sharedInstance(),
                userInfo:[AVAudioSessionInterruptionTypeKey:type.rawValue])
        }
        interrupt(.began)
        for _ in 0..<100 where display.state != .failed { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertEqual(display.state,.failed)
        interrupt(.ended)
        try await Task.sleep(nanoseconds:100_000_000)
        XCTAssertFalse(display.playing)
        XCTAssertEqual(display.session,first.session)
        XCTAssertEqual(display.origin,origin)
        XCTAssertTrue(display.canRequest)
        XCTAssertTrue(display.caption.contains("105 bpm"))
        display.clear()
        display.pictureInPictureController(pip,failedToStartPictureInPictureWithError:CocoaError(.userCancelled))
        interrupt(.began)
        XCTAssertEqual(display.state,.idle)
        XCTAssertNil(display.session)
    }

    func testWindowOwnershipFollowsOnlyLiveScenes() {
        let a = UUID(), b = UUID(), c = UUID()
        var windows = TrainingWindows()
        windows.register(a)
        windows.register(b)
        XCTAssertEqual(windows.owner,a)
        windows.claim(c)
        XCTAssertEqual(windows.owner,a)
        windows.claim(b)
        windows.register(a)
        XCTAssertEqual(windows.owner,b)
        windows.remove(a)
        windows.claim(a)
        XCTAssertEqual(windows.owner,b)
        windows.register(c)
        windows.remove(b)
        XCTAssertEqual(windows.owner,c)
        windows.remove(c)
        XCTAssertNil(windows.owner)
        windows.register(a)
        XCTAssertEqual(windows.owner,a)
    }
}

extension DisplayTests {
    func testAdditionalReadingsRespectScopeAndPrivacy() throws {
        var settings = PersonalSettings()
        settings.metrics["expanded.BIKE"] = ["cadence","resistance","power","speed","duration","heart_rate"]
        settings.displays["BIKE"] = DisplayOptions(selected:.liveMore)
        let decoded = try PortablePreferences.decode(PortablePreferences.encode(settings))
        XCTAssertEqual(decoded.metrics,settings.metrics)
        let options = try XCTUnwrap(decoded.displays["BIKE"])
        let w = Workout(device:"Ride",machine:"BIKE",family:"DEMO",staged:false)
        func frame(_ choice:DisplayOptions,monitoring:Bool = false) -> WorkoutDisplaySnapshot {
            .make(id:w.id,now:10,date:Date(),recorder:monitoring ? nil : Recorder(w),
                live:Reading(cadence:63,resistance:6,speed:2,heart:124,watts:90),
                machine:"BIKE",connected:true,demo:false,reviewing:false,feedback:nil,
                options:choice,settings:decoded,localize:{ $0 })
        }
        let first = frame(DisplayOptions())
        XCTAssertEqual(first.tiles.count,2)
        XCTAssertEqual(first.page,"pipLive")
        let second = frame(options)
        XCTAssertEqual(second.page,"pipLiveMore")
        XCTAssertEqual(second.tiles.count,6)
        XCTAssertEqual(second.tiles.suffix(2).map(\.value),["00:00","124 bpm"])
        XCTAssertEqual(frame(options,monitoring:true).tiles.map(\.value),["63.0 rpm","6","90 W","7.2 km/h",label("not_recording"),"124 bpm"])
        XCTAssertEqual(frame(options,monitoring:true).page,"pipLiveMore")
        XCTAssertFalse(first.spoken.contains("124 bpm"))
    }
}

extension DisplayTests {
    @MainActor func testProtectedDataTransitionDropsQueuedFramesAndRequiresNewSample() async throws {
        let display = PictureInPictureCoordinator()
        let view = UIView(frame:CGRect(x:0,y:0,width:400,height:225))
        let first = snapshot(), window = UUID()
        display.attach(to:view,session:first.session,window:window)
        defer { display.clear() }
        display.present(first)
        for _ in 0..<100 where display.frames == 0 { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertTrue(display.caption.contains("105 bpm"))
        let prior = display.frames
        if display.canRequest { display.start() }
        for _ in 0..<4 { display.present(first) }
        display.setProtectedDataAvailable(false)
        display.setProtectedDataAvailable(false)
        XCTAssertFalse(display.canRequest)
        XCTAssertFalse(display.needsUpdates)
        XCTAssertTrue(display.caption.isEmpty)
        display.present(first)
        if let pip = display.controller {
            display.pictureInPictureController(pip,setPlaying:false)
            XCTAssertFalse(display.paused)
            XCTAssertFalse(display.pictureInPictureControllerTimeRangeForPlayback(pip).isValid)
            var replies = [Bool]()
            display.pictureInPictureController(pip,restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:{ replies.append($0) })
            XCTAssertEqual(replies,[false])
        }
        try await Task.sleep(nanoseconds:100_000_000)
        display.setProtectedDataAvailable(true)
        XCTAssertTrue(display.caption.isEmpty)
        XCTAssertEqual(display.frames,prior)
        XCTAssertFalse(display.playing)
        XCTAssertEqual(display.session,first.session)
        XCTAssertEqual(display.origin,window)
        let fresh = WorkoutDisplaySnapshot.make(id:first.session,now:21,date:Date(),recorder:nil,
            live:Reading(cadence:66,heart:114),machine:"BIKE",connected:true,demo:true,reviewing:false,
            feedback:nil,options:DisplayOptions(),localize:{ $0 })
        display.present(fresh)
        for _ in 0..<100 where display.frames == prior { try await Task.sleep(nanoseconds:20_000_000) }
        XCTAssertTrue(display.caption.contains("114 bpm"))
        XCTAssertFalse(display.caption.contains("105 bpm"))
        XCTAssertFalse(display.playing)
    }

    func testReducedPixelBudgetUsesSameSnapshot() throws {
        let data = snapshot()
        let power = OSAllocatedUnfairLock(initialState:false)
        let renderer = WorkoutFrameRenderer(lowPower:{ power.withLock { $0 } })
        var previous = CMTime.zero
        // Keep the renderer and logical size across the power transitions.
        for (low,request,expected) in [(false,1324,1280),(true,1324,800),(false,1324,1280),
                                       (true,340,640),(false,340,640),(true,800,800),(false,800,800)] {
            power.withLock { $0 = low }
            let frame = try XCTUnwrap(renderer.frame(data,width:request,paused:nil))
            let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(frame))
            XCTAssertEqual(CVPixelBufferGetWidth(buffer),expected)
            XCTAssertEqual(CVPixelBufferGetHeight(buffer),expected*3/4)
            let pts = CMSampleBufferGetPresentationTimeStamp(frame)
            XCTAssertGreaterThan(pts,previous)
            previous = pts
            // Expanded retains the second row at every render size.
            XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer,.readOnly),kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
            let pixels = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to:UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            for left in [42,416] {
                let valueInk = (374..<410).contains { y in
                    (left..<left+342).contains { x in
                        pixels[y*expected/800*stride + x*expected/800*4 + 1] < 75
                    }
                }
                XCTAssertTrue(valueInk)
            }
        }
    }
}
