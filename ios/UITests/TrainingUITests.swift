import XCTest
import UIKit

extension XCUIElement {
    // typeText can return before the keyboard posts the new accessibility
    // value. Wait for the exact text without sending the keystrokes again.
    func assertTypedValue(_ text:String,file:StaticString = #filePath,line:UInt = #line) {
        let typed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",text),object:self)
        XCTAssertEqual(XCTWaiter.wait(for:[typed],timeout:4),.completed,identifier,file:file,line:line)
        XCTAssertEqual(value as? String,text,identifier,file:file,line:line)
    }
}

final class TrainingUITests: XCTestCase {
    private func capture(_ name:String) {
        Thread.sleep(forTimeInterval:0.65)
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // iPadOS can restore a floating window. Drags in the empty part of
    // the desktop cannot scroll the workout. Use its actual scene bounds.
    private func scene(_ app:XCUIApplication,button:String) -> XCUIElement {
        let window = app.windows.containing(.button,identifier:button).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout:5),button)
        // A containing query is evaluated again on every frame read. The
        // history filter, for example, leaves the List after the first drag.
        // Bind the actual window before scrolling any of its children away.
        let bounds = window.frame
        let scene = app.windows.allElementsBoundByIndex.first {
            $0.frame == bounds && $0.buttons[button].firstMatch.exists
        }
        XCTAssertNotNil(scene,button)
        print("REVEAL_WINDOW",button,app.frame,bounds)
        return scene ?? window
    }

    private func reveal(_ target:XCUIElement,app:XCUIElement) {
        for _ in 0..<10 {
            let screen = app.frame
            let exists = target.exists
            let pos = exists ? target.frame : CGRect.zero
            if exists && target.isHittable && pos.midY < screen.maxY-74 && pos.midY > screen.minY+76 { return }
            let earlier = exists && !pos.isEmpty && pos.midY < screen.midY
            // Drag inside the actual scrolling area. A full-screen flick can skip
            // the entire card or start on the pinned footer on a compact device.
            let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.05,dy:earlier ? 0.30 : 0.60))
            let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.05,dy:earlier ? 0.60 : 0.30))
            start.press(forDuration:0.1,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.22)
        }
        XCTAssertTrue(target.isHittable,target.description)
    }

    private func trace(_ clock:XCUIElement,session:String? = nil,writes:Int) -> (id:String, point:Int) {
        let raw = clock.value as? String ?? ""
        func value(_ key:String) -> String {
            raw.split(separator:" ").first { $0.hasPrefix(key+"=") }.map { String($0.dropFirst(key.count+1)) } ?? ""
        }
        let id = value("id")
        XCTAssertNotNil(UUID(uuidString:id))
        if let session { XCTAssertEqual(id,session) }
        XCTAssertEqual(value("writes"),String(writes))
        let point = Int(value("point")) ?? -1
        XCTAssertGreaterThanOrEqual(point,0)
        print("WINDOW_TRACE",clock.label,raw)
        return (id,point)
    }

    // This runs on each simulator model, including those where AVKit
    // reports no PiP support. Actual cross-app windows use the PiP suite.
    func testDisplayAvailabilityAndWorkoutContinuity() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-demoFixture","-pipTrace","-AppleLanguages","(en)"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .pad { _ = app.fullScreenForMeasurement() }
        func press(_ name:String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:10),name)
            XCTAssertTrue(button.isHittable,name)
            button.tap()
        }
        press("start")
        let timer = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(timer.waitForExistence(timeout:8))
        let first = trace(timer,writes:0)
        let originalClock = timer.frame
        capture("display-before")
        press("pipToggle")
        let action = app.buttons["pipStart"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout:6))
        func field(_ key:String) throws -> String {
            let raw = try XCTUnwrap(action.value as? String)
            let pair = try XCTUnwrap(raw.split(separator:" ").first { $0.hasPrefix(key + "=") })
            return String(pair.dropFirst(key.count+1))
        }
        for _ in 0..<16 {
            if let count = try Int(field("frames")),count >= 2 { break }
            Thread.sleep(forTimeInterval:0.4)
        }
        let frames = try XCTUnwrap(Int(field("frames")))
        XCTAssertGreaterThanOrEqual(frames,2)
        let status = try XCTUnwrap(action.value as? String)
        print("DISPLAY_AVAILABILITY",status)
        XCTAssertEqual(try field("preview"),"true")
        XCTAssertEqual(try field("automatic"),try field("supported"))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'pip-page-'")).count,2)
        XCTAssertFalse(app.switches["pipRotate"].exists)
        switch try field("supported") {
        case "false":
            XCTAssertTrue(status.hasPrefix("unavailable"))
            XCTAssertFalse(action.isEnabled)
            let notice = app.staticTexts["pip-unavailable"].firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout:4))
            XCTAssertTrue(notice.label.contains("workout screen"))
            if !notice.isHittable { reveal(notice,app:scene(app,button:"pipToggle")) }
            capture("display-unavailable")
        case "true":
            XCTAssertTrue(action.isEnabled)
            XCTAssertTrue(action.isHittable)
            XCTAssertTrue(app.frame.contains(action.frame))
            capture("display-supported")
        default: XCTFail(status)
        }
        Thread.sleep(forTimeInterval:2)
        XCTAssertGreaterThan(try XCTUnwrap(Int(field("frames"))),frames)
        let during = trace(action,session:first.id,writes:0)
        XCTAssertGreaterThan(during.point,first.point)
        press("pip-dismiss")
        XCTAssertFalse(action.exists)
        XCTAssertEqual(timer.frame.minY,originalClock.minY,accuracy:1)
        XCTAssertTrue(timer.isHittable)
        XCTAssertGreaterThanOrEqual(trace(timer,session:first.id,writes:0).point,during.point)
        press("pause")
        let dock = app.buttons["pipToggle"].firstMatch
        XCTAssertTrue((dock.value as? String ?? "").contains("automatic=false"))
        capture("display-return")
        press("finish")
        press("save")
        press("close-report")
    }

    func testTrainingAndRecovery() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-demoFixture","-mbepFixture","-exportTest","-AppleLanguages","(en)"]
        app.launch()
        func press(_ id:String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:12),id)
            if !button.isHittable || id == "more" { reveal(button,app:scene(app,button:id)) }
            XCTAssertTrue(button.isHittable,id)
            button.tap()
        }
        if app.buttons["finish"].exists { press("finish"); press("save"); press("close-report") }
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:10))
        capture("ready")
        press("start")
        let cadence = app.descendants(matching:.any)["metric-cadence"].firstMatch
        XCTAssertTrue(cadence.waitForExistence(timeout:5))
        XCTAssertTrue((cadence.value as? String)?.contains("revolutions per minute") == true)
        XCTAssertTrue(app.staticTexts["elapsed"].waitForExistence(timeout:8))
        press("more")
        capture("awaiting")
        let feedback = app.staticTexts["feedback"]
        XCTAssertTrue(feedback.waitForExistence(timeout:4))
        let match = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@", "Reading matches"),object:feedback)
        XCTAssertEqual(XCTWaiter.wait(for:[match],timeout:15),.completed)
        capture("matched")
        let running = app.staticTexts["elapsed"].label
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval:3)
        app.activate()
        XCTAssertGreaterThan(app.staticTexts["elapsed"].label,running)
        XCTAssertEqual(app.buttons.matching(identifier:"finish").count,1)
        capture("active-return")
        press("less")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.staticTexts["feedback"].waitForExistence(timeout:8))
        capture("landscape")
        if app.frame.height < 490 && app.frame.width >= 540 {
            XCTAssertTrue(feedback.firstMatch.isHittable)
            XCTAssertTrue(app.buttons["pause"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["finish"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["less"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["more"].firstMatch.isHittable)
        }
        XCUIDevice.shared.orientation = .portrait
        let lowered = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@", "Reading matches"),object:feedback)
        XCTAssertEqual(XCTWaiter.wait(for:[lowered],timeout:15),.completed)
        let actual = app.staticTexts["reported-level"].firstMatch
        XCTAssertTrue(actual.waitForExistence(timeout:6))
        let lastReading = actual.label
        press("pause")
        capture("paused")
        let before = app.staticTexts["elapsed"].label
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval:3)
        app.activate()
        XCTAssertEqual(app.staticTexts["elapsed"].label,before)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout:12))
        XCTAssertTrue(actual.waitForExistence(timeout:6))
        XCTAssertEqual(actual.label,lastReading)
        XCTAssertEqual(app.staticTexts["elapsed"].label,before)
        capture("recovered-level")
        press("pause")
        press("finish")
        capture("finish")
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(app.buttons["save"].firstMatch.waitForExistence(timeout:8))
        capture("finish-landscape")
        // After rotation XCUI can enumerate the same native alert action
        // twice. Both the accessible name and the hit rectangle must agree.
        let alerts = app.alerts
        XCTAssertEqual(alerts.count,1)
        let choices = alerts.firstMatch.buttons
        let targets = choices.allElementsBoundByIndex.map { ($0.identifier,$0.label,$0.frame) }
        print("FINISH_BUTTONS",targets)
        let save = choices.matching(identifier:"save")
        let cancel = choices.matching(NSPredicate(format:"label == 'Cancel'"))
        XCTAssertTrue(save.firstMatch.exists && cancel.firstMatch.exists)
        let saveFrame = save.firstMatch.frame, cancelFrame = cancel.firstMatch.frame
        for (identifier,title,frame) in targets {
            XCTAssertTrue((identifier == "save" && title == "Finish and save" && frame == saveFrame)
                          || (title == "Cancel" && frame == cancelFrame))
            XCTAssertGreaterThanOrEqual(frame.height,44)
        }
        XCTAssertEqual(save.firstMatch.label,"Finish and save")
        XCTAssertFalse(choices.matching(NSPredicate(format:"identifier == 'discard' OR label CONTAINS[c] 'discard'")).firstMatch.exists)
        XCTAssertTrue(save.firstMatch.isHittable && cancel.firstMatch.isHittable)
        XCTAssertFalse(save.firstMatch.frame.intersects(cancel.firstMatch.frame))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["save"].firstMatch.waitForExistence(timeout:8))
        press("Cancel")
        let dismissed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:app.buttons["save"])
        XCTAssertEqual(XCTWaiter.wait(for:[dismissed],timeout:4),.completed)
        press("finish")
        press("save")
        press("close-report")
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:12))
        app.terminate()
        app.launch()
        press("History")
        capture("history")
        let records = app.buttons.matching(NSPredicate(format:"identifier MATCHES 'record-[0-9A-F-]{36}'"))
        let stored = records.firstMatch
        reveal(stored,app:scene(app,button:"history-filters"))
        XCTAssertEqual(records.count,1)
        XCTAssertTrue(stored.isHittable)
        capture("history-saved-row")
        stored.tap()
        revealSampleExport(in:app)
        capture("detail")
        for file in ["samples.csv","sessions.csv"] {
            press(file)
            let cancel = app.buttons["Cancel"].firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout:12))
            capture("export-"+file)
            cancel.tap()
            XCTAssertTrue(app.buttons[file].waitForExistence(timeout:8))
        }
        capture("export-cancelled")
        let close = app.buttons["close-detail"].firstMatch
        if close.exists {
            XCTAssertTrue(close.isHittable)
            XCTAssertTrue(app.buttons["record-more"].firstMatch.isHittable)
            XCTAssertGreaterThan(close.frame.minY,app.buttons["History"].firstMatch.frame.maxY)
            close.tap()
            XCTAssertTrue(app.buttons["history-search"].firstMatch.waitForExistence(timeout:8))
            XCTAssertFalse(close.exists)
            capture("detail-closed")
        }
    }

    func testDefaultConnectionAndLocalHistory() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages","(en)"]
        app.launch()
        let connect = app.buttons["connect"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["start"].exists)
        capture("cold-real")
        connect.tap()
        let scan = app.buttons["scan"].firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout:12))
        XCTAssertFalse(app.switches["demo"].firstMatch.value as? String == "1")
        capture("devices-real")
        app.swipeUp()
        capture("devices-diagnostics")
        app.buttons["History"].firstMatch.tap()
        capture("history-real")
        XCTAssertFalse(app.staticTexts["Demo mode"].exists)
        app.terminate()
    }

    func testErrorAndReconnect() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-demoFixture","-faultFixture","-AppleLanguages","(en)"]
        app.launch()
        func press(_ id:String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:10),id)
            if !button.isHittable || id == "more" { reveal(button,app:scene(app,button:id)) }
            XCTAssertTrue(button.isHittable,id)
            button.tap()
        }
        func check(_ status:String) {
            let predicate = NSPredicate(format:"label CONTAINS %@",status)
            let wait = XCTNSPredicateExpectation(predicate:predicate,object:app.staticTexts["feedback"].firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:6),.completed)
        }
        press("start")
        press("more")
        check("Sending")
        XCTAssertFalse(app.buttons["more"].firstMatch.isEnabled)
        capture("sending")
        check("Failed")
        XCTAssertTrue(app.staticTexts["reported-level"].exists)
        XCTAssertEqual(app.staticTexts["level-value"].firstMatch.label,"Level 6")
        capture("failed")
        press("more")
        check("Target 7 · Set · write only")
        XCTAssertFalse(app.staticTexts["reported-level"].exists)
        XCTAssertEqual(app.staticTexts["level-value"].firstMatch.label,"Level 7")
        capture("write-only")
        press("less")
        XCTAssertTrue(app.buttons["reconnect"].waitForExistence(timeout:8))
        let clock = app.staticTexts["elapsed"].firstMatch
        let stopped = clock.label
        XCTAssertFalse(app.buttons["pause"].firstMatch.isEnabled)
        capture("interrupted")
        Thread.sleep(forTimeInterval:2)
        press("reconnect")
        XCTAssertEqual(clock.label,stopped)
        XCTAssertFalse(app.staticTexts["feedback"].exists)
        capture("reconnected")
        press("pause")
        Thread.sleep(forTimeInterval:2)
        XCTAssertGreaterThan(clock.label,stopped)
        press("finish")
        press("save")
        press("close-report")
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:10))
        app.terminate()
    }

    func testPermissionDeniedAndExplicitDemo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-deniedFixture","-AppleLanguages","(en)"]
        app.launch()
        let connect = app.buttons["connect"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout:10))
        connect.tap()
        XCTAssertTrue(app.buttons["Open Settings"].waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["scan"].firstMatch.isEnabled)
        capture("denied")
        let toggle = app.switches["demo"].firstMatch
        // The extra settings row can push the switch below the visible list.
        // In a floating iPad window, app-relative drags can land on the desktop.
        let devices = scene(app,button:"scan")
        reveal(toggle,app:devices)
        XCTAssertTrue(toggle.isEnabled)
        XCTAssertEqual(toggle.value as? String,"0")
        capture("denied-switch")
        let switchPoint = toggle.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
            .withOffset(CGVector(dx:-28,dy:0))
        XCTAssertTrue(devices.frame.contains(switchPoint.screenPoint))
        switchPoint.tap()
        XCTAssertTrue(app.staticTexts["Demo mode"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
        capture("demo-enabled")
        app.terminate()
        app.launch()
        XCTAssertTrue(connect.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["start"].exists)
        XCTAssertFalse(app.staticTexts["Demo mode"].exists)
        capture("denied-reopened")
        app.terminate()
    }

    func testStagedRotationAndSave() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-demoFixture","-AppleLanguages","(en)"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .pad { _ = app.fullScreenForMeasurement() }
        let staged = app.buttons["plan-warmup_elliptical"].firstMatch
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:10))
        reveal(staged,app:scene(app,button:"start"))
        XCTAssertTrue(staged.isHittable)
        staged.tap()
        capture("staged-ready")
        let go = app.buttons["start-plan"].firstMatch
        XCTAssertTrue(go.waitForExistence(timeout:8))
        go.tap()
        let clock = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout:8))
        XCTAssertTrue(clock.isHittable, "Starting a plan should bring the timer back on screen")
        capture("staged-start")
        // A second rotation while UIKit still advertises the old hit point
        // can send a tap outside the window. Require the real button bounds
        // in both orientations. Include the portrait wait in the latency check.
        let pause = app.buttons["pause"].firstMatch
        let originalBounds = app.frame
        let cover = app.workoutCoverPane(in:originalBounds)
        func waitForLayout(landscape:Bool) {
            let stable = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
                let bounds = app.frame, button = pause.frame
                print("ROTATION_LAYOUT",landscape,bounds,button)
                return (bounds.width > bounds.height) == landscape && !button.isEmpty &&
                    bounds.contains(button) && button.width > button.height && pause.isHittable
            },object:pause)
            XCTAssertEqual(XCTWaiter.wait(for:[stable],timeout:6),.completed)
        }
        let beforeTurn = clock.label
        XCUIDevice.shared.orientation = .landscapeLeft
        if let cover {
            // The outer display stays portrait. Check physical orientation,
            // live data and the unobscured controls in that fixed viewport.
            // Real cover-to-inner transitions are exercised in testPostureTransitions.
            XCTAssertEqual(XCUIDevice.shared.orientation,.landscapeLeft)
            let ticking = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@",beforeTurn),object:clock)
            XCTAssertEqual(XCTWaiter.wait(for:[ticking],timeout:5),.completed)
            waitForLayout(landscape:false)
            XCTAssertEqual(app.frame,originalBounds)
            XCTAssertTrue(cover.contains(clock.frame) && cover.contains(pause.frame))
            XCTAssertTrue(clock.isHittable && app.buttons["finish"].firstMatch.isHittable)
            print("ROTATION_COVER",cover,beforeTurn,clock.label)
            capture("staged-cover-turned")
        } else {
            waitForLayout(landscape:true)
            capture("staged-landscape")
        }
        if app.frame.height < 490 && app.frame.width >= 540 {
            let title = app.staticTexts["level-title"].firstMatch
            let toggle = app.switches["automatic"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout:4))
            XCTAssertTrue(toggle.isHittable)
            XCTAssertEqual(title.label,"Resistance")
            XCTAssertTrue(app.frame.contains(title.frame))
            XCTAssertGreaterThan(title.frame.width,3 * title.frame.height,
                                 "The switch must leave the English resistance heading on one line")
            XCTAssertFalse(title.frame.intersects(toggle.frame))
            print("ROTATION_LEVEL",title.frame,toggle.frame)
            XCTAssertTrue(app.buttons["stage-overview"].firstMatch.isHittable)
            XCTAssertTrue(clock.isHittable)
            XCTAssertTrue(app.buttons["pause"].firstMatch.isHittable)
            let remaining = app.descendants(matching:.any)["stage-remaining"].firstMatch
            XCTAssertTrue(remaining.waitForExistence(timeout:4))
            XCTAssertGreaterThan(remaining.frame.minY,clock.frame.maxY)
            let tabs = app.tabBars.firstMatch
            let lowerLimit = tabs.exists ? tabs.frame.minY : app.frame.maxY
            XCTAssertLessThanOrEqual(remaining.frame.maxY,lowerLimit)
            XCTAssertTrue(remaining.isHittable)
        }
        let rotating = ProcessInfo.processInfo.systemUptime
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(landscape:false)
        if cover != nil { XCTAssertEqual(XCUIDevice.shared.orientation,.portrait) }
        pause.tap()
        let settled = ProcessInfo.processInfo.systemUptime-rotating
        print("ROTATE_PAUSE_SECONDS",settled)
        XCTAssertLessThan(settled,15,"Returning to portrait must not stall the pause action")
        capture("staged-paused")
        let held = clock.label
        app.buttons["finish"].firstMatch.tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout:8))
        XCTAssertEqual(held,clock.label)
        app.buttons["save"].firstMatch.tap()
        let close = app.buttons["close-report"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout:12))
        close.tap()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:8))
        app.terminate()
    }

    // At POSTURE markers 0/2/4/6/8/10 use Device Hub to close, open,
    // partially open, open, close and open. At 3 rotate the inner display
    // left, and at 7 rotate it back. XCUIDevice can rotate the inactive
    // cover while the foreground window on the inner display stays still.
    func testPostureTransitions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let store = UUID().uuidString
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-demoFixture", "-delayedFeedback", "-exportTest", "-pipTrace", "-AppleLanguages", "(en)"]
        app.launch()
        func press(_ name:String) {
            let action = app.buttons[name].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout:10))
            if !action.isHittable { reveal(action,app:app) }
            XCTAssertTrue(action.isHittable,name)
            action.tap()
        }
        let timer = app.staticTexts["elapsed"].firstMatch
        func inspect(_ phase:String, _ element:XCUIElement, session:String, writes:Int) {
            XCTAssertTrue(element.waitForExistence(timeout:10))
            var closed = [CGFloat](), open = [CGFloat]()
            var orientations = [Bool]()
            var lastPoint = -1
            for i in 0..<12 {
                print("POSTURE",phase,i,element.label)
                capture("posture-\(phase)-\(i)")
                Thread.sleep(forTimeInterval:4)
                XCTAssertTrue(element.exists || element.waitForExistence(timeout:5))
                let size = app.frame.size
                print("POSTURE_SIZE",phase,i,size)
                if i == 2 || i == 3 || i == 6 || i == 7 {
                    let scene = app.windows.firstMatch.frame.size
                    print("POSTURE_WINDOW",phase,i,scene)
                    XCTAssertGreaterThan(min(scene.width,scene.height),0)
                    orientations.append(scene.width > scene.height)
                }
                if phase == "pending" {
                    let status = element.label
                    XCTAssertTrue(status.contains("Target 7"),status)
                    XCTAssertFalse(status.contains("matches"),status)
                }
                // The short edge distinguishes cover from inner before and
                // after both rotations, independent of the window orientation.
                let width = min(size.width,size.height)
                if i == 0 || i == 8 { closed.append(width) }
                if i == 2 || i == 10 { open.append(width) }
                if phase != "confirmation" {
                    let point = trace(timer,session:session,writes:writes).point
                    XCTAssertGreaterThan(point,lastPoint)
                    lastPoint = point
                }
            }
            XCTAssertGreaterThan(open.min() ?? 0,closed.max() ?? 0,phase)
            XCTAssertNotEqual(orientations[0],orientations[1],phase)
            XCTAssertNotEqual(orientations[2],orientations[3],phase)
            XCTAssertEqual(orientations[0],orientations[3],phase)
        }
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        press("start")
        XCTAssertTrue(timer.waitForExistence(timeout:10))
        let original = trace(timer,writes:0)
        press("pipToggle")
        let status = app.buttons["pipToggle"].firstMatch
        let picture = app.buttons["pipStart"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout:8))
        let supported = (picture.value as? String ?? "").contains("supported=true")
        if supported {
            let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:picture)
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:10),.completed)
            press("pipStart")
            let playing = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value BEGINSWITH 'active'"),object:status)
            XCTAssertEqual(XCTWaiter.wait(for:[playing],timeout:10),.completed)
        } else {
            XCTAssertTrue((picture.value as? String ?? "").contains("supported=false"))
            XCTAssertFalse(picture.isEnabled)
            XCTAssertTrue(app.staticTexts["pip-unavailable"].firstMatch.waitForExistence(timeout:4))
        }
        if !supported { press("pip-dismiss") }
        print("POSTURE_PREVIEW",status.value as Any)
        capture("posture-preview")
        inspect("recording",timer,session:original.id,writes:0)
        let display = status.value as? String ?? ""
        print("POSTURE_AFTER",display)
        XCTAssertTrue(display.contains("restores=0 "))
        XCTAssertGreaterThan(trace(status,session:original.id,writes:0).point,original.point)
        if supported {
            if display.hasPrefix("active") { press("pipToggle"); press("pipStart") }
            else { XCTAssertTrue(display.contains("stops=1 ")) }
        }
        let beforeWrite = trace(timer,session:original.id,writes:0)
        XCTAssertGreaterThan(beforeWrite.point,original.point)
        let first = timer.label
        press("more")
        let feedback = app.staticTexts["feedback"].firstMatch
        inspect("pending",feedback,session:original.id,writes:1)
        XCTAssertTrue(feedback.label.contains("Target 7"))
        XCTAssertFalse(feedback.label.contains("matches"))
        XCTAssertGreaterThan(trace(timer,session:original.id,writes:1).point,beforeWrite.point)
        XCTAssertGreaterThan(timer.label,first)
        press("finish")
        inspect("confirmation",app.buttons["save"].firstMatch,session:original.id,writes:1)
        press("Cancel")
        XCTAssertTrue(timer.waitForExistence(timeout:5))
        XCTAssertGreaterThan(trace(timer,session:original.id,writes:1).point,beforeWrite.point)
        press("finish")
        press("save")
        press("close-report")
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:12))
    }

    // Use the actual SpringBoard menu on an unfolded Duo. A narrow preview
    // would not exercise the background/foreground handoff into Split View.
    func testDuoSplitView() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let store = UUID().uuidString
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-demoFixture", "-delayedFeedback", "-pipTrace", "-exportTest", "-AppleLanguages", "(en)"]
        app.launch()
        func tap(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), name)
            if !button.isHittable { reveal(button,app:app.windows.firstMatch) }
            XCTAssertTrue(button.isHittable, name)
            button.tap()
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        capture("split-ready")
        let original = app.windows.firstMatch.frame
        print("FULL", original, app.frame)
        if app.buttons["finish"].firstMatch.exists { tap("finish"); tap("save"); tap("close-report") }
        tap("start")
        let timer = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(timer.waitForExistence(timeout: 10))
        let originalTrace = trace(timer,writes:0)
        tap("more")
        capture("split-request")
        print("REQUEST_DUO_HOME")
        // Device Hub Home acts on the inner display. The simulated button may target the cover.
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 18) || app.state == .runningBackgroundSuspended)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = home.icons.matching(NSPredicate(format: "label BEGINSWITH 'OpenMOBI Deb'")).firstMatch
        for _ in 0..<2 where !icon.exists { home.swipeLeft() }
        capture("split-home")
        XCTAssertTrue(icon.exists)
        print("ICON", icon.frame)
        icon.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).press(forDuration: 1)
        capture("split-menu")
        let split = home.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'Split View' OR label CONTAINS '分屏'")
        ).firstMatch
        XCTAssertTrue(split.waitForExistence(timeout: 5))
        split.tap()
        capture("split-other")
        // The tree also contains icons behind the running workout. Never tap
        // their stale coordinates: that could hit a workout control instead.
        let other = home.icons.matching(NSPredicate(format: "label IN %@", ["Files","文件","檔案"])).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout:5))
        XCTAssertGreaterThan(other.frame.minX, original.midX)
        print("OTHER",other.frame)
        other.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        Thread.sleep(forTimeInterval: 2)
        capture("split-active")
        XCTAssertTrue(XCUIApplication(bundleIdentifier:"com.apple.DocumentsApp").wait(for:.runningForeground,timeout:5))
        let current = app.windows.firstMatch.frame
        print("SPLIT", original, current, app.frame)
        XCTAssertLessThan(current.width * current.height, original.width * original.height * 0.65)
        XCTAssertTrue(timer.exists)
        let first = timer.label
        XCTAssertTrue(app.staticTexts["feedback"].firstMatch.label.contains("Target 7"))
        Thread.sleep(forTimeInterval: 3)
        XCTAssertGreaterThan(timer.label, first)
        XCTAssertGreaterThan(trace(timer,session:originalTrace.id,writes:1).point,originalTrace.point)
        tap("finish")
        capture("split-confirm")
        tap("save")
        tap("close-report")
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 10))
    }

    func testWindowOwnership() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let store = UUID().uuidString
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-demoFixture","-delayedFeedback","-twoWindows","-exportTest","-pipTrace","-AppleLanguages","(en)"]
        app.launch()
        // iPadOS briefly offers the other windows above the Home indicator.
        Thread.sleep(forTimeInterval:5)
        capture("window-ready")
        func action(_ id:String) -> XCUIElement {
            app.buttons.matching(identifier:id).matching(NSPredicate(format:"enabled == true")).firstMatch
        }
        func tap(_ id:String) {
            let button = action(id)
            XCTAssertTrue(button.waitForExistence(timeout:15),id)
            XCTAssertTrue(button.isHittable,id)
            button.tap()
        }
        if action("takeover").exists { tap("takeover") }
        if action("finish").exists { tap("finish"); tap("save"); tap("close-report") }
        tap("start")
        let clock = app.staticTexts.matching(identifier:"elapsed").matching(NSPredicate(format:"enabled == true")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        let firstTrace = trace(clock,writes:0)
        if !action("more").isHittable {
            reveal(action("more"),app:app.windows.containing(.button,identifier:"new-window").firstMatch)
        }
        tap("more")
        capture("window-one")
        tap("new-window")
        Thread.sleep(forTimeInterval:4)
        capture("window-two")
        print("WINDOWS",app.windows.allElementsBoundByIndex.map { $0.frame })
        tap("takeover")
        capture("window-takeover")
        XCTAssertGreaterThan(trace(clock,session:firstTrace.id,writes:1).point,firstTrace.point)
        XCTAssertEqual(app.buttons.matching(identifier:"pause").matching(NSPredicate(format:"enabled == true")).count,1)
        tap("pause")
        let held = clock.label
        XCUIDevice.shared.orientation = .landscapeLeft
        capture("window-landscape")
        XCTAssertEqual(clock.label,held)
        tap("finish")
        capture("window-confirm")
        tap("save")
        tap("close-report")
        XCTAssertTrue(action("start").waitForExistence(timeout:10))
        capture("window-saved")
        let scene = app.windows.containing(.button,identifier:"new-window").firstMatch
        let original = scene.frame
        func resize(to width:Double, _ height:Double) {
            let corner = scene.coordinate(withNormalizedOffset:CGVector(dx:1,dy:1))
                .withOffset(CGVector(dx:-6,dy:-6))
            let end = scene.coordinate(withNormalizedOffset:CGVector(dx:width,dy:height))
            corner.press(forDuration:0.35,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.3)
            Thread.sleep(forTimeInterval:1)
            print("RESIZE", original, scene.frame)
        }
        resize(to:0.72,0.84)
        capture("window-resized")
        resize(to:0.61,0.9)
        capture("window-narrow")
        XCTAssertLessThan(scene.frame.width,original.width)
        app.typeKey("d",modifierFlags:.command)
        XCTAssertTrue(app.switches["demo"].firstMatch.waitForExistence(timeout:8))
        capture("window-devices")
        app.typeKey("t",modifierFlags:.command)
        XCTAssertTrue(action("start").waitForExistence(timeout:8))
        tap("start")
        XCTAssertTrue(clock.waitForExistence(timeout:8))
        resize(to:1.35,1.12)
        capture("window-running")
        let control = action("more")
        let next = trace(clock,writes:1)
        XCTAssertNotEqual(next.id,firstTrace.id)
        reveal(control,app:scene)
        capture("window-control")
        tap("more")
        resize(to:0.82,0.95)
        let pending = app.staticTexts.matching(identifier:"feedback").matching(NSPredicate(format:"enabled == true")).firstMatch
        capture("window-pending")
        XCTAssertTrue(pending.isHittable)
        XCTAssertTrue(pending.label.contains("Target 7"),pending.label)
        XCTAssertFalse(pending.label.contains("matches"),pending.label)
        XCTAssertLessThan(pending.frame.maxY, action("finish").frame.minY)
        XCTAssertGreaterThan(trace(clock,session:next.id,writes:2).point,next.point)
        tap("finish")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(action("save").waitForExistence(timeout:8))
        capture("window-confirm-portrait")
        tap("save")
        tap("close-report")
        XCTAssertTrue(action("start").waitForExistence(timeout:10))
    }

    // Tile two live scenes with system gestures. Two overlaid windows are
    // not sufficient: both frames must be visible at the same time.
    func testTiledWindows() { tiledWindows(withPicture:false) }

    func testTiledPictureRestoration() { tiledWindows(withPicture:true) }

    private func tiledWindows(withPicture:Bool) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        let store = UUID().uuidString
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-demoFixture","-twoWindows","-pipTrace","-delayedFeedback","-exportTest","-AppleLanguages","(en)"]
        app.launch()
        Thread.sleep(forTimeInterval:6)
        func control(_ name:String) -> XCUIElement {
            app.buttons.matching(identifier:name).matching(NSPredicate(format:"enabled == true")).firstMatch
        }
        func press(_ name:String) {
            let item = control(name)
            XCTAssertTrue(item.waitForExistence(timeout:10),name)
            XCTAssertTrue(item.isHittable,name)
            item.tap()
        }
        if control("takeover").isHittable { press("takeover") }
        let screen = app.fullScreenForMeasurement(landscape:true)
        XCTAssertGreaterThan(screen.width,screen.height)
        capture("tile-start")
        press("start")
        let clock = app.staticTexts.matching(identifier:"elapsed").matching(NSPredicate(format:"enabled == true")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout:8))
        let initial = trace(clock,writes:0)
        let active = app.windows.containing(.button,identifier:"new-window").firstMatch
        let other = app.windows.containing(.button,identifier:"takeover").firstMatch
        func revealWindowControls(_ window:XCUIElement, captureName:String) {
            // iPadOS can reopen either scene full-screen. The arrangement
            // buttons only appear after dragging its bottom corner inwards.
            guard window.frame.width >= screen.width-1 else { return }
            let handle = window.coordinate(withNormalizedOffset:CGVector(dx:1,dy:1))
                .withOffset(CGVector(dx:-6,dy:-6))
            let target = window.coordinate(withNormalizedOffset:CGVector(dx:0.72,dy:0.84))
            handle.press(forDuration:0.35,thenDragTo:target,withVelocity:.slow,thenHoldForDuration:0.25)
            Thread.sleep(forTimeInterval:2)
            capture(captureName)
            XCTAssertLessThan(window.frame.width,screen.width-1)
        }
        revealWindowControls(active,captureName:"tile-windowed")
        let increase = control("more")
        reveal(increase,app:active)
        press("more")
        let picture = control("pipToggle")
        func assertPlaying() {
            XCTAssertTrue(picture.waitForExistence(timeout:8))
            let raw = picture.value as? String ?? ""
            print("TILE_DISPLAY",raw)
            XCTAssertTrue(raw.hasPrefix("active"))
            XCTAssertTrue(raw.contains("restores=0 stops=0 "))
            XCTAssertGreaterThan(trace(picture,session:initial.id,writes:1).point,initial.point)
        }
        if withPicture {
            press("pipToggle")
            XCTAssertTrue(control("pipStart").waitForExistence(timeout:12))
            capture("tile-inline")
            press("pipStart")
            Thread.sleep(forTimeInterval:3)
            assertPlaying()
            capture("tile-picture")
        }
        press("new-window")
        Thread.sleep(forTimeInterval:4)
        capture("tile-second")
        // With only one window, choosing Left brings up Home to select a
        // second app. Open both scenes first, then ask iPadOS to tile them.
        XCTAssertTrue(other.waitForExistence(timeout:8))
        XCTAssertTrue(control("takeover").isHittable)
        revealWindowControls(other,captureName:"tile-second-windowed")
        XCTAssertTrue(control("takeover").isHittable)
        print("TILE_BEFORE",screen,active.frame,other.frame)
        app.openArrangementMenu(screen,window:other)
        capture("arrange-pair")
        let shell = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let menu = shell.buttons.allElementsBoundByIndex.filter {
            let rect = $0.frame
            return (40...64).contains(rect.width) && (40...64).contains(rect.height)
                && screen.contains(rect) && $0.isHittable
        }
        for item in menu { print("TILE_OPTION",item.label,item.frame) }
        // The second column of Fill & Arrange is below Move to Right.
        // Limit the search to buttons in the system window controls menu.
        let rightNames = ["Right","Right Half","Move to Right","Tile Right","右侧","右半部分","右半边","靠右","移到右侧","右"]
        guard let anchor = menu.first(where:{ rightNames.contains($0.label) }),
              let pair = menu.first(where:{
                  abs($0.frame.midX-anchor.frame.midX)<4 &&
                  abs($0.frame.width-anchor.frame.width)<4 &&
                  (60...100).contains($0.frame.midY-anchor.frame.midY)
              }) else {
            XCTFail("No side-by-side pair in system arrangement menu")
            return
        }
        print("TILE_CHOICE",pair.label,pair.frame)
        pair.tap()
        Thread.sleep(forTimeInterval:2)
        capture("tile-pair")
        let placed = [active.frame,other.frame].sorted { $0.minX < $1.minX }
        print("TILE_AFTER",screen,placed)
        // With the Dock visible, iPadOS tiles both windows at 697 of
        // 820 points. Require the same row and height in both layouts.
        XCTAssertEqual(placed[0].minY,placed[1].minY,accuracy:1)
        XCTAssertEqual(placed[0].height,placed[1].height,accuracy:1)
        for rect in placed {
            XCTAssertTrue(screen.insetBy(dx:-1,dy:-1).contains(rect))
            XCTAssertGreaterThanOrEqual(rect.height,screen.height*0.85)
            XCTAssertGreaterThan(rect.width,screen.width*0.33)
            XCTAssertLessThan(rect.width,screen.width*0.64)
        }
        XCTAssertLessThan(placed[0].minX,screen.minX+32)
        XCTAssertGreaterThan(placed[1].maxX,screen.maxX-32)
        XCTAssertLessThanOrEqual(placed[0].maxX,placed[1].minX+1)
        XCTAssertLessThan(placed[1].minX-placed[0].maxX,36)
        XCTAssertTrue(control("takeover").isHittable)
        XCTAssertTrue(control("finish").isHittable)
        let pending = active.staticTexts["feedback"].firstMatch
        XCTAssertTrue(pending.label.contains("Target 7"))
        XCTAssertFalse(pending.label.contains("matches"))
        let before = trace(clock,session:initial.id,writes:1)
        XCTAssertGreaterThan(before.point,initial.point)
        if withPicture { assertPlaying() }
        press("takeover")
        Thread.sleep(forTimeInterval:3)
        capture("tile-owned")
        XCTAssertGreaterThan(trace(clock,session:initial.id,writes:1).point,before.point)
        XCTAssertEqual(app.buttons.matching(identifier:"pause").matching(NSPredicate(format:"enabled == true")).count,1)
        if withPicture {
            for i in 0..<6 {
                capture("tile-playing-\(i)")
                assertPlaying()
            }
            // Use the system restore control on the same A16 and orientation
            // as the repeated close/restore scenario.
            XCUIDevice.shared.press(.home)
            XCUIDevice.shared.orientation = .portrait
            let settings = XCUIApplication(bundleIdentifier:"com.apple.Preferences")
            settings.activate()
            XCTAssertTrue(settings.wait(for:.runningForeground,timeout:10))
            Thread.sleep(forTimeInterval:3)
            capture("tile-settings")
            let shell = XCUIApplication(bundleIdentifier:"com.apple.springboard")
            let restore = shell.buttons.matching(NSPredicate(format:"label IN %@",
                ["恢复全屏幕","Restore Full Screen","Restore Fullscreen","Restore Full Screen Video"])).firstMatch
            if !restore.exists || !restore.isHittable {
                settings.revealPictureControls()
            }
            XCTAssertTrue(restore.waitForExistence(timeout:5))
            capture("tile-restore")
            restore.tap()
            XCTAssertTrue(app.wait(for:.runningForeground,timeout:12))
            XCTAssertTrue(control("close-test-window").waitForExistence(timeout:8))
            Thread.sleep(forTimeInterval:2)
            capture("tile-restored")
            let raw = picture.value as? String ?? ""
            print("TILE_RETURN",raw)
            XCTAssertTrue(raw.contains("restores=1 stops=1 "))
            XCTAssertGreaterThan(trace(picture,session:initial.id,writes:1).point,before.point)
            XCTAssertEqual(app.buttons.matching(identifier:"finish").matching(NSPredicate(format:"enabled == true")).count,1)
        }
        press("finish")
        capture("tile-confirm")
        press("save")
        press("close-report")
        capture("tile-saved")
        XCTAssertTrue(control("start").waitForExistence(timeout:10))
        press("close-test-window")
    }

    func testLanguageMatrix() {
        languageMatrix(["de","zh-Hans","zh-Hant","en","ja","ko"])
    }

    func testLargerText() {
        languageMatrix(["de","zh-Hans"],verifyCancellation:true)
    }

    private func languageMatrix(_ languages:[String],verifyCancellation:Bool = false) {
        continueAfterFailure = false
        let tabs = [
            "de":["Training","Verlauf","Geräte","Optionen"],"zh-Hans":["训练","记录","设备","设置"],
            "zh-Hant":["訓練","紀錄","裝置","設定"],"en":["Train","History","Devices","Settings"],
            "ja":["トレーニング","履歴","デバイス","設定"],"ko":["운동","기록","기기","설정"]
        ]
        for language in languages {
            guard let labels = tabs[language] else { XCTFail(language); return }
            let app = XCUIApplication()
            app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
            app.launchArguments = ["-AppleLanguages","(\"\(language)\")","-languageFixture"]
            app.launch()
            func press(_ key:String, up:Bool = true) {
                let button = app.buttons[key].firstMatch
                let card = key == "plan-warmup_elliptical"
                func levelViewport() -> CGRect {
                    let screen = app.frame
                    let scroll = app.scrollViews.containing(.button,identifier:key).firstMatch
                    let viewport = scroll.exists ? screen.intersection(scroll.frame) : screen
                    let bottom = min(viewport.maxY,app.buttons["pause"].firstMatch.frame.minY)
                    return CGRect(x:viewport.minX,y:viewport.minY,width:viewport.width,
                                  height:max(0,bottom-viewport.minY))
                }
                // Lazy containers build rows only near the visible area.
                // Avoid starting a drag on the search field or a value editor.
                for attempt in 0..<14 {
                    let exists = button.waitForExistence(timeout:0.7)
                    let frame = exists ? button.frame : .zero
                    let safe = !card || (frame.midY < app.frame.maxY-94 && frame.midY > app.frame.minY+160)
                    // XCTest reports a partially clipped button as hittable.
                    // Keep the entire target above the dock before pressing it.
                    if exists && button.isHittable && safe &&
                        (key != "more" || levelViewport().insetBy(dx:0,dy:6).contains(frame)) { break }
                    let towardBottom = frame.isEmpty ? up : frame.midY > app.frame.midY
                    if key == "more" {
                        // Stacked actions move the footer up on a compact screen.
                        // The portrait dashboard is centered on iPad. Drag inside
                        // its scroll view, clear of the fixed actions and slider.
                        let screen = app.frame
                        let viewport = levelViewport()
                        let dock = app.buttons["pause"].firstMatch.frame
                        let top = max(viewport.minY+22,screen.minY+max(150,screen.height*0.30))
                        let bottom = min(viewport.maxY-22,screen.minY+screen.height*0.61,dock.minY-40)
                        XCTAssertGreaterThan(viewport.width,44)
                        XCTAssertGreaterThan(bottom,top+44)
                        let x = viewport.minX-screen.minX+22
                        print("LARGE_SCROLL",language,attempt,screen,viewport,frame,x,top,bottom)
                        let origin = app.coordinate(withNormalizedOffset:.zero)
                        let start = origin.withOffset(CGVector(dx:x,dy:(towardBottom ? bottom : top)-screen.minY))
                        let end = origin.withOffset(CGVector(dx:x,dy:(towardBottom ? top : bottom)-screen.minY))
                        start.press(forDuration:0.1,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.22)
                        continue
                    }
                    if card {
                        // The equipment Menu intercepts a drag from the centre
                        // of the SE. Start on the visible card title, or in the
                        // 16 pt gutter when a lazy row has yet to appear.
                        let screen = app.frame
                        let title = frame.minY + 16
                        let onCard = !frame.isEmpty && title > screen.minY+150 &&
                            title < screen.maxY-99 && attempt.isMultiple(of:2)
                        let x = onCard ? frame.minX+48 : screen.minX+12
                        let y = onCard ? title : screen.minY+screen.height*(towardBottom ? 0.78 : 0.37)
                        let delta = min(243,screen.height*0.30)
                        let origin = app.coordinate(withNormalizedOffset:.zero)
                        let start = origin.withOffset(CGVector(dx:x-screen.minX,dy:y-screen.minY))
                        let endY = min(screen.maxY-104,max(screen.minY+140,y+(towardBottom ? -delta : delta)))
                        start.press(forDuration:0.08,thenDragTo:start.withOffset(CGVector(dx:0,dy:endY-y)),
                            withVelocity:.slow,thenHoldForDuration:0.22)
                        continue
                    }
                    let low = app.coordinate(withNormalizedOffset:CGVector(dx:0.06,dy:0.66))
                    let high = app.coordinate(withNormalizedOffset:CGVector(dx:0.06,dy:0.38))
                    (towardBottom ? low : high).press(forDuration:0.1,thenDragTo:towardBottom ? high : low,
                        withVelocity:.slow,thenHoldForDuration:0.2)
                }
                XCTAssertTrue(button.exists,key)
                XCTAssertTrue(button.isHittable,key)
                if key == "more" {
                    let frame = button.frame, viewport = levelViewport()
                    XCTAssertGreaterThanOrEqual(frame.width,44)
                    XCTAssertGreaterThanOrEqual(frame.height,44)
                    XCTAssertTrue(viewport.insetBy(dx:0,dy:6).contains(frame))
                    print("LARGE_REACHED",language,frame,viewport)
                    capture(language+"-level-action")
                }
                if card {
                    XCTAssertLessThan(button.frame.midY,app.frame.maxY-94)
                    capture(language+"-visible-card")
                }
                button.tap()
            }
            func selectMonth(_ prefix:String, in scene:XCUIElement) {
                let picker = app.buttons["history-period-picker"].firstMatch
                let segments = app.buttons["history-period-month"].firstMatch
                if segments.exists { return }
                // Button frames are in screen coordinates. A floating iPad
                // window can have a nonzero origin even when app.frame does not.
                XCTAssertTrue(scene.waitForExistence(timeout:5))
                let bounds = scene.frame
                for _ in 0..<4 {
                    if picker.exists && picker.isHittable && picker.frame.maxY < bounds.maxY-90 { break }
                    // On the SE start below the owner menu at AX5.
                    let low = scene.coordinate(withNormalizedOffset:CGVector(dx:0.55,dy:0.805))
                    let high = scene.coordinate(withNormalizedOffset:CGVector(dx:0.55,dy:0.40))
                    low.press(forDuration:0.08,thenDragTo:high,withVelocity:.slow,thenHoldForDuration:0.2)
                }
                XCTAssertTrue(picker.exists && picker.isHittable)
                print("PERIOD_BOUNDS",app.frame,bounds,picker.frame)
                XCTAssertTrue(bounds.contains(picker.frame))
                XCTAssertLessThan(picker.frame.maxY,bounds.maxY-90)
                capture(prefix+"-period")
                picker.tap()
                let month = language == "de" ? "Monat" : "月"
                let option = app.buttons[month].firstMatch
                XCTAssertTrue(option.waitForExistence(timeout:5))
                option.tap()
                XCTAssertTrue(picker.label.contains(month) || (picker.value as? String) == month)
                capture(prefix+"-month")
            }
            XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:12))
            if verifyCancellation && UIDevice.current.userInterfaceIdiom == .pad {
                let home = app.windows.containing(.button,identifier:"connect").firstMatch
                let display = XCUIApplication(bundleIdentifier:"com.apple.springboard").frame
                if !home.frame.contains(display.insetBy(dx:2,dy:2)) {
                    // iPadOS can reopen the resized scene from a previous run.
                    // Exercise it before restoring the full-size comparison.
                    capture(language+"-window-home")
                    press(labels[1])
                    selectMonth(language+"-window",in:app.windows.containing(.button,identifier:"history-filters").firstMatch)
                    press(labels[0])
                    _ = app.fullScreenForMeasurement(anchor:"connect")
                    app.terminate()
                    app.launch()
                    XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:12))
                }
                XCTAssertTrue(home.frame.contains(display.insetBy(dx:2,dy:2)))
            }
            XCTAssertEqual(app.buttons.matching(identifier:"connect").count,1)
            capture(language+"-cold")
            if verifyCancellation && app.frame.width >= 700 {
                // iPadOS may keep its hidden-windows notice over the list
                // until the first touch. Keep both full screen captures.
                let title = app.staticTexts[language == "de" ? "Freies Training" : "自由运动"].firstMatch
                let connect = app.buttons["connect"].firstMatch
                let card = app.buttons["plan-warmup_elliptical"].firstMatch
                XCTAssertTrue(title.isHittable)
                XCTAssertTrue(card.isHittable)
                let headerY = connect.frame.midY
                let cardY = card.frame.midY
                title.tap()
                XCTAssertTrue(connect.isHittable)
                XCTAssertTrue(card.isHittable)
                XCTAssertEqual(connect.frame.midY,headerY,accuracy:1)
                XCTAssertEqual(card.frame.midY,cardY,accuracy:1)
                capture(language+"-cold-settled")
            }
            if language == "de" && !verifyCancellation {
                let search = app.textFields["plan-search"].firstMatch
                XCTAssertTrue(search.waitForExistence(timeout:5))
                XCTAssertTrue(search.isHittable)
                XCTAssertEqual(search.label,"Training suchen")
                if app.frame.height <= 667 {
                    XCTAssertEqual(search.placeholderValue,"Suchen")
                }
                search.tap()
                search.typeText("San")
                search.assertTypedValue("San")
                capture(language+"-query")
                search.typeText("ft")
                search.assertTypedValue("Sanft")
                search.typeText("\n")
                let clear = app.buttons["clear-plan-search"].firstMatch
                XCTAssertTrue(clear.waitForExistence(timeout:5))
                XCTAssertEqual(clear.label,"Suche löschen")
                XCTAssertTrue(app.buttons["plan-warmup_elliptical"].firstMatch.waitForExistence(timeout:5))
                capture(language+"-filtered")
                clear.tap()
                XCTAssertTrue(clear.waitForNonExistence(timeout:4))
                capture(language+"-cleared")
            }
            press(labels[1])
            capture(language+"-history")
            if verifyCancellation { selectMonth(language,in:app) }
            press(labels[3])
            capture(language+"-settings")
            press(labels[2])
            capture(language+"-devices")
            let scan = app.buttons["scan"].firstMatch
            if !scan.waitForExistence(timeout:3) || scan.frame.maxY > app.frame.maxY-75 {
                reveal(scan,app:app)
                if scan.frame.maxY > app.frame.maxY-75 {
                    let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.10,dy:0.65))
                    let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.10,dy:0.42))
                    start.press(forDuration:0.1,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.22)
                }
                XCTAssertLessThanOrEqual(scan.frame.maxY,app.frame.maxY-66)
                XCTAssertGreaterThanOrEqual(scan.frame.minY,app.frame.minY+44)
                capture(language+"-scan")
            }
            XCTAssertTrue(scan.exists)
            XCTAssertEqual(app.buttons.matching(identifier:"scan").count,1)
            let demo = app.switches["demo"].firstMatch
            reveal(demo,app:app)
            capture(language+"-demo-choice")
            demo.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
            XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
            capture(language+"-home")
            press("plan-warmup_elliptical")
            capture(language+"-plan")
            press("start-plan")
            XCTAssertTrue(app.staticTexts["elapsed"].waitForExistence(timeout:8))
            func checkActions() {
                let pause = app.buttons["pause"].firstMatch
                let finish = app.buttons["finish"].firstMatch
                XCTAssertTrue(pause.isHittable && finish.isHittable,language)
                for button in [pause,finish] {
                    XCTAssertGreaterThanOrEqual(button.frame.width,44)
                    XCTAssertGreaterThanOrEqual(button.frame.height,44)
                    XCTAssertTrue(app.frame.contains(button.frame))
                    XCTAssertFalse(button.label.isEmpty)
                }
                XCTAssertFalse(pause.frame.intersects(finish.frame))
            }
            capture(language+"-running")
            checkActions()
            press("more")
            XCTAssertTrue(app.staticTexts["feedback"].waitForExistence(timeout:5))
            capture(language+"-pending")
            checkActions()
            let pending = ProcessInfo.processInfo.systemUptime
            press("pause",up:false)
            let delay = ProcessInfo.processInfo.systemUptime-pending
            print("DOCK_PAUSE_SECONDS",language,delay)
            XCTAssertLessThan(delay,12)
            capture(language+"-paused")
            checkActions()
            press("finish",up:false)
            XCTAssertTrue(app.buttons["save"].firstMatch.waitForExistence(timeout:6))
            capture(language+"-confirm")
            if verifyCancellation {
                let cancel = app.alerts.firstMatch.buttons[language == "de" ? "Abbrechen" : "取消"].firstMatch
                let save = app.buttons["save"].firstMatch
                XCTAssertTrue(cancel.isHittable && save.isHittable)
                XCTAssertFalse(cancel.frame.intersects(save.frame))
                XCTAssertTrue(app.frame.contains(cancel.frame))
                if language == "de" {
                    let alert = app.alerts.firstMatch
                    let note = alert.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "Laständerung")).firstMatch
                    XCTAssertTrue(note.exists)
                    if note.frame.maxY > min(save.frame.minY,cancel.frame.minY) {
                        let lower = CGVector(dx:0.5,dy:0.45)
                        let upper = CGVector(dx:0.5,dy:0.08)
                        alert.coordinate(withNormalizedOffset:lower).press(forDuration:0.1,
                            thenDragTo:alert.coordinate(withNormalizedOffset:upper),withVelocity:.slow,thenHoldForDuration:0.18)
                        capture(language+"-end-note")
                        XCTAssertLessThanOrEqual(note.frame.maxY,min(save.frame.minY,cancel.frame.minY)+1)
                    }
                }
                cancel.tap()
                XCTAssertTrue(app.buttons["finish"].firstMatch.waitForExistence(timeout:6))
                XCTAssertTrue(app.staticTexts["elapsed"].firstMatch.exists)
                capture(language+"-back")
                press("finish")
                XCTAssertTrue(save.waitForExistence(timeout:6))
            }
            press("save")
            press("close-report")
            XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:8))
            app.terminate()
        }
    }

    private func revealSampleExport(in app:XCUIApplication) {
        // SwiftUI's List only constructs export rows as they approach the screen.
        let samples = app.buttons["samples.csv"].firstMatch
        for _ in 0..<8 {
            if samples.waitForExistence(timeout:1), samples.isHittable { return }
            if app.buttons["close-detail"].firstMatch.exists {
                let low = app.coordinate(withNormalizedOffset:CGVector(dx:0.79,dy:0.72))
                let high = app.coordinate(withNormalizedOffset:CGVector(dx:0.79,dy:0.30))
                low.press(forDuration:0.1,thenDragTo:high,withVelocity:.slow,thenHoldForDuration:0.2)
            } else { app.swipeUp() }
        }
        XCTAssertTrue(samples.isHittable,"Sample export must be reachable in the saved report")
    }

    // Only for a dedicated simulator with an interrupted one-hour demo.
    // Recovery shares this test's isolated store. A new UUID on relaunch
    // would open an empty database and leave the actual workout untested.
    func testTimedTraining() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let store = UUID().uuidString
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-demoFixture","-mbepFixture","-exportTest","-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:12))
        app.buttons["start"].tap()
        let started = ProcessInfo.processInfo.systemUptime
        var stopped:Double = 0
        let label = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout:8))
        for minute in 1...60 {
            let until = started + stopped + Double(minute*60)
            while ProcessInfo.processInfo.systemUptime < until { Thread.sleep(forTimeInterval:1) }
            XCTAssertEqual(app.state,.runningForeground)
            let clock = label.label
            let seconds = clock.split(separator:":").compactMap { Int($0) }.reduce(0) { $0*60+$1 }
            print("SOAK_MINUTE",minute,clock,Date(),ProcessInfo.processInfo.systemUptime)
            XCTAssertGreaterThanOrEqual(seconds,minute*60-5)
            XCTAssertLessThan(seconds,minute*60+8)
            if minute % 10 == 0 || minute == 1 { capture("minute-\(minute)") }
            if minute == 30 {
                app.buttons["pause"].firstMatch.tap()
                let frozenAt = ProcessInfo.processInfo.systemUptime
                let held = label.label
                let level = app.staticTexts["reported-level"].firstMatch
                XCTAssertTrue(level.waitForExistence(timeout:6))
                let observed = level.label
                capture("half-paused")
                app.terminate()
                app.launch()
                XCTAssertTrue(label.waitForExistence(timeout:12))
                XCTAssertEqual(label.label,held)
                XCTAssertTrue(level.waitForExistence(timeout:6))
                XCTAssertEqual(level.label,observed)
                capture("half-reopened")
                Thread.sleep(forTimeInterval:3)
                XCTAssertEqual(label.label,held)
                XCTAssertEqual(app.buttons.matching(identifier:"finish").count,1)
                app.buttons["pause"].firstMatch.tap()
                stopped += ProcessInfo.processInfo.systemUptime - frozenAt
                Thread.sleep(forTimeInterval:3)
                XCTAssertGreaterThan(label.label,held)
                capture("half-resumed")
            }
        }
        let reached = NSPredicate(format:"label BEGINSWITH '01:'")
        let wait = XCTNSPredicateExpectation(predicate:reached,object:label)
        XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:15),.completed)
        app.buttons["finish"].firstMatch.tap()
        XCTAssertTrue(app.buttons["save"].firstMatch.waitForExistence(timeout:8))
        capture("hour-confirm")
        app.buttons["save"].firstMatch.tap()
        XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:20))
        capture("hour-report")
        app.buttons["close-report"].firstMatch.tap()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:12))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["History"].firstMatch.waitForExistence(timeout:12))
        app.buttons["History"].firstMatch.tap()
        let records = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'record-'"))
        reveal(records.firstMatch,app:app)
        XCTAssertEqual(records.count,1)
        capture("hour-history")
        records.firstMatch.tap()
        capture("hour-overview")
        revealSampleExport(in:app)
        capture("hour-detail")
        app.buttons["samples.csv"].firstMatch.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout:20))
        capture("hour-sample-file")
        cancel.tap()
    }
}
