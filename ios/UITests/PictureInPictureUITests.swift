import XCTest

final class PictureInPictureUITests: XCTestCase {
    private func capture(_ title: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = title
        a.lifetime = .keepAlways
        add(a)
    }

    func testSystemWindow() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let store = UUID().uuidString
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-AppleLanguages", "(en)", "-demoFixture", "-pipTrace", "-pipMeasure", "-exportTest"]
        app.launch()
        func press(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 12), id)
            for _ in 0..<5 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable, id)
            button.tap()
        }
        press("plan-warmup_elliptical")
        press("start-plan")
        // The standard warm-up has its own automatic adjustment at 120 s.
        // Disable it through the real switch to isolate system gestures.
        let mode = app.switches["automatic"].firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout:10))
        for _ in 0..<4 where !mode.isHittable { app.swipeUp() }
        XCTAssertEqual(mode.value as? String,"1")
        mode.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.5)).tap()
        XCTAssertEqual(mode.value as? String,"0")
        capture("pip-manual")
        press("pipToggle")
        Thread.sleep(forTimeInterval: 2)
        let button = app.buttons["pipStart"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        for _ in 0..<4 where !button.isHittable { app.swipeUp() }
        for _ in 0..<12 where !button.isEnabled { Thread.sleep(forTimeInterval: 0.65) }
        capture("pip-inline")
        print("inline availability", button.value as Any)
        guard button.isEnabled else { throw XCTSkip("AVKit did not permit PiP") }
        let status = app.buttons["pipToggle"].firstMatch
        XCTAssertFalse(app.switches["pipRotate"].exists)
        XCTAssertTrue(app.buttons["pip-page-pipLive"].firstMatch.isSelected)
        if !button.isHittable { app.swipeDown() }
        button.tap()
        Thread.sleep(forTimeInterval: 3)
        capture("pip-start")
        print("PiP post-start", status.value as Any)
        for _ in 0..<8 where (status.value as? String)?.hasPrefix("starting") == true {
            Thread.sleep(forTimeInterval: 1)
        }
        print("PiP after request", status.value as Any)
        XCTAssertTrue((status.value as? String)?.hasPrefix("active") == true)
        let sessionID = value("id")
        XCTAssertNotNil(sessionID)
        var lastPoint = Int(value("point") ?? "") ?? 0
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        capture("pip-home")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10))
        for i in 0...16 {
            Thread.sleep(forTimeInterval: 1)
            capture("pip-settings-\(i)")
        }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func value(_ key: String) -> String? {
            let text = status.value as? String ?? ""
            return text.split(separator: " ").first { $0.hasPrefix(key+"=") }.map { String($0.dropFirst(key.count+1)) }
        }
        let restore = springboard.buttons.matching(NSPredicate(format: "label IN %@",
            ["恢复全屏幕","Restore Full Screen","Restore Fullscreen","Restore Full Screen Video"])).firstMatch
        let close = springboard.buttons.matching(NSPredicate(format: "label IN %@",
            ["关闭画中画","Close Picture in Picture","Close Picture-in-Picture"])).firstMatch
        var restores = 0
        for i in 1...20 {
            if i > 1 {
                XCTAssertTrue(status.waitForExistence(timeout: 10))
                XCTAssertFalse(button.exists)
                XCTAssertTrue(app.staticTexts["elapsed"].firstMatch.isHittable)
                press("pipToggle")
                XCTAssertTrue(button.isHittable)
                XCTAssertTrue(app.buttons["pip-page-pipLive"].firstMatch.isSelected)
                capture("pip-ready-\(i)")
                button.tap()
                for _ in 0..<10 where !(status.value as? String ?? "").hasPrefix("active") {
                    Thread.sleep(forTimeInterval: 0.75)
                }
                XCTAssertTrue((status.value as? String ?? "").hasPrefix("active"))
                // Wait for live content after AVKit starts. A successful
                // request alone doesn't prove that the next frame arrived.
                let initialFrames = try XCTUnwrap(Int(value("frames") ?? ""))
                for _ in 0..<12 {
                    if (Int(value("frames") ?? "") ?? 0) > initialFrames { break }
                    Thread.sleep(forTimeInterval: 0.2)
                }
                XCTAssertGreaterThan(try XCTUnwrap(Int(value("frames") ?? "")),initialFrames)
                XCTAssertTrue((status.value as? String ?? "").hasPrefix("active"))
                settings.activate()
                XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10))
                Thread.sleep(forTimeInterval: 2)
            }
            let restoring = !i.isMultiple(of: 2)
            let systemButton = restoring ? restore : close
            capture("pip-observe-\(i)")
            // SpringBoard's buttons can arrive after the dimming layer,
            // which also hides the brand used to locate a light window.
            // Never guess coordinates or relaunch a lost session.
            for attempt in 0..<10 {
                if systemButton.exists && systemButton.isHittable { break }
                if let (rect,_) = try? settings.pictureRect() {
                    // Tap between the top row and the central playback key.
                    let point = CGVector(dx:rect.midX,dy:rect.minY+rect.height*0.24)
                    springboard.coordinate(withNormalizedOffset:point).tap()
                    break
                }
                print("PIP_LOCATING",i,attempt)
                Thread.sleep(forTimeInterval:0.3)
            }
            capture("pip-system-\(i)")
            XCTAssertTrue(systemButton.waitForExistence(timeout: 3))
            XCTAssertTrue(systemButton.isHittable)
            systemButton.tap()
            if restoring {
                restores += 1
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
            } else {
                Thread.sleep(forTimeInterval: 2)
                XCTAssertEqual(settings.state, .runningForeground)
                app.activate()
            }
            Thread.sleep(forTimeInterval: 1)
            capture("pip-reopened-\(i)")
            print("PiP post-stop \(i)", status.value as Any)
            XCTAssertTrue(app.buttons["finish"].firstMatch.exists)
            XCTAssertEqual(value("id"), sessionID)
            XCTAssertEqual(value("restores"), String(restores))
            XCTAssertEqual(value("stops"), String(i))
            let replaced = Int(value("replaced") ?? "") ?? -1
            let blocked = Int(value("blocked") ?? "") ?? -1
            XCTAssertGreaterThanOrEqual(replaced,0)
            XCTAssertGreaterThanOrEqual(blocked,0)
            XCTAssertEqual(value("dropped"),String(replaced+blocked))
            XCTAssertEqual(value("running"), "true")
            XCTAssertEqual(value("writes"), "0")
            let point = Int(value("point") ?? "") ?? 0
            XCTAssertGreaterThan(point, lastPoint)
            lastPoint = point
        }
        // The iPadOS window shelf can cover an enabled, hittable button.
        // Check the frame before tapping, while the system prompt is visible.
        let finish = app.buttons["finish"].firstMatch
        if app.frame.width >= 740 && app.frame.height >= 740 {
            print("PIP_DOCK",app.frame,finish.frame)
            XCTAssertGreaterThanOrEqual(app.frame.maxY-finish.frame.maxY,64)
        }
        press("finish")
        capture("pip-finish-confirm")
        press("save")
        press("close-report")
        XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
    }
}
