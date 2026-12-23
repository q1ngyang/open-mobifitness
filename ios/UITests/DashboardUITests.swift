import XCTest
import UIKit

extension XCUIApplication {
    // Duo's cover reserves a vertical system strip even when the device
    // rotates. The AX window includes the strip, unlike the workout pane.
    func workoutCoverPane(in screen:CGRect) -> CGRect? {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              screen.size == CGSize(width:466,height:678) else { return nil }
        let actions = buttons["pause"].firstMatch.frame.union(buttons["pipToggle"].firstMatch.frame)
        let pane = CGRect(x:actions.minX-10,y:screen.minY,width:actions.width+20,height:screen.height)
        XCTAssertTrue(screen.insetBy(dx:-1,dy:0).contains(pane))
        XCTAssertTrue((360...400).contains(pane.width))
        return pane
    }
}

final class DashboardUITests:XCTestCase {
    private var app:XCUIApplication!
    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages","(en)","-AppleLocale","en_US","-demoFixture","-pipTrace"]
    }
    private func capture(_ name:String) {
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
    private func reveal(_ element:XCUIElement) {
        for _ in 0..<6 where !element.isHittable {
            if !element.frame.isEmpty && element.frame.midY < app.frame.midY { app.swipeDown() } else { app.swipeUp() }
        }
        XCTAssertTrue(element.isHittable,element.description)
    }
    private func visibleButton(_ id:String) -> XCUIElement {
        let button = app.buttons[id].firstMatch
        if !button.waitForExistence(timeout:4) { app.swipeUp() }
        XCTAssertTrue(button.waitForExistence(timeout:8),id)
        reveal(button)
        return button
    }
    private func tap(_ id:String) { visibleButton(id).tap() }
    private var clock:XCUIElement { app.staticTexts["elapsed"].firstMatch }
    private func field(_ key:String) -> String? {
        (clock.value as? String)?.split(separator:" ").first { $0.hasPrefix(key+"=") }.map { String($0.dropFirst(key.count+1)) }
    }
    private func checkFirstScreenPresets() {
        let scene = app.windows.containing(.button,identifier:"exit-control").firstMatch
        XCTAssertTrue(scene.waitForExistence(timeout:5))
        let bounds = scene.frame
        // Smaller phones and floating windows also exercise scrolling below.
        guard bounds.width >= 390, bounds.width < 600, bounds.height >= 844 else { return }
        let footer = scene.buttons["start"].firstMatch.frame
        for level in [4,8,12,18] {
            let button = scene.buttons["preset-\(level)"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:4))
            let rect = button.frame
            print("PRESET_FRAME",level,rect,footer.minY)
            XCTAssertTrue(button.isHittable && bounds.contains(rect))
            XCTAssertGreaterThanOrEqual(min(rect.width,rect.height),44)
            XCTAssertLessThanOrEqual(rect.maxY,footer.minY-12)
        }
    }

    // Do not reveal or scroll to a tile before checking its actual screen bounds.
    func testFirstScreenWorkoutInstruments() throws {
        try checkFirstScreen()
    }

    func testChineseWorkoutInstruments() throws {
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-demoFixture","-pipTrace"]
        try checkFirstScreen()
    }

    func testMatchedDashboard() throws {
        try checkMatchedDashboard(dark:false)
    }

    func testDarkMatchedDashboard() throws {
        try checkMatchedDashboard(dark:true)
    }

    private func checkMatchedDashboard(dark:Bool) throws {
        if UIDevice.current.userInterfaceIdiom == .pad {
            app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-demoFixture","-pipTrace"]
        }
        app.launchArguments.append("-dashboardReference")
        if dark { app.launchArguments.append("-darkReference") }
        try checkFirstScreen(matched:true)
    }

    private func checkFirstScreen(matched:Bool = false) throws {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = pad ? .landscapeLeft : .portrait
        // On a cold simulator the initial orientation can be unknown.
        // Restoring it leaves the interface in landscape for the next case.
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let first = app.buttons["start"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout:12))
        if pad { _ = app.fullScreenForMeasurement(landscape:true) }
        for staged in matched ? [false,true] : [true,false] {
            if staged {
                tap(matched ? "plan-steady20_elliptical" : "plan-warmup_elliptical")
                tap("start-plan")
            } else { tap("start") }
            XCTAssertTrue(clock.waitForExistence(timeout:10))
            let dock = app.buttons["pause"].firstMatch
            XCTAssertTrue(dock.waitForExistence(timeout:5))
            let id = try XCTUnwrap(field("id"))
            let fields = staged && !matched ? ["distance","calories","cadence","heart_rate","power","speed"] :
                                  ["cadence","heart_rate","distance","calories","power","speed"]
            let screen = app.windows.containing(.button,identifier:"pause").firstMatch.frame
            let wide = screen.width >= 740 && screen.width > screen.height
            let pane = app.workoutCoverPane(in:screen) ?? screen
            let capacity = wide || pane.width >= 448 ? 6 : 4
            let name = (matched ? "same-" : "") + (staged ? "staged" : "free")
            if matched { Thread.sleep(forTimeInterval:1) }
            capture(name+"-initial")
            print("WORKOUT_VIEW",name,screen,clock.frame,dock.frame,field("writes") ?? "")
            if pane != screen { print("WORKOUT_COVER",name,pane) }
            XCTAssertTrue(clock.isHittable && dock.isHittable)
            XCTAssertTrue(app.buttons["finish"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["pipToggle"].firstMatch.isHittable)
            for key in fields.prefix(capacity) {
                let tile = app.descendants(matching:.any)["metric-"+key].firstMatch
                XCTAssertTrue(tile.waitForExistence(timeout:3),key)
                let rect = tile.frame
                print("METRIC_VIEW",key,rect)
                XCTAssertTrue(tile.isHittable && pane.contains(rect),key)
                XCTAssertLessThanOrEqual(rect.maxY,dock.frame.minY,key)
                if wide && staged { XCTAssertGreaterThan(rect.minX,clock.frame.maxX,key) }
            }
            if matched {
                XCTAssertFalse(app.tabBars.firstMatch.isHittable)
                XCTAssertTrue(app.buttons["leave-workout"].firstMatch.isHittable)
                XCTAssertTrue(app.buttons["edit-metrics"].firstMatch.isHittable)
                if wide || (!staged && screen.height >= 844) {
                    let buttons = [4,8,12,18].map { app.buttons["preset-"+String($0)].firstMatch }
                    for item in buttons {
                        print("FIRST_PRESET",item.identifier,item.frame,dock.frame)
                        XCTAssertTrue(item.isHittable && screen.contains(item.frame))
                        XCTAssertLessThanOrEqual(item.frame.maxY,dock.frame.minY)
                        XCTAssertEqual(item.frame.minY,buttons[0].frame.minY,accuracy:1)
                    }
                }
                if !staged {
                    tap("connection")
                    capture("device-menu")
                    // Compact iOS menus can expose a menu item instead of a
                    // button. Wait for the menu before attempting any scroll.
                    let devices = app.descendants(matching:.any)["workout-devices"].firstMatch
                    if devices.waitForExistence(timeout:3) {
                        devices.tap()
                    } else {
                        let title = pad ? "设备" : "Devices"
                        let action = app.descendants(matching:.any).matching(
                            NSPredicate(format:"label == %@ AND identifier != 'connection'",title)).firstMatch
                        XCTAssertTrue(action.waitForExistence(timeout:4))
                        XCTAssertTrue(action.isHittable)
                        action.tap()
                    }
                    tap("return-workout")
                    XCTAssertTrue(clock.waitForExistence(timeout:6))
                }
            }
            if wide {
                XCTAssertFalse(app.buttons["next-metrics"].firstMatch.isEnabled)
                let level = app.buttons["more"].firstMatch
                XCTAssertTrue(level.isHittable)
                XCTAssertLessThanOrEqual(level.frame.maxY,dock.frame.minY)
            } else if capacity == 4 {
                tap("next-metrics")
                for key in fields.dropFirst(capacity) {
                    let tile = app.descendants(matching:.any)["metric-"+key].firstMatch
                    XCTAssertTrue(tile.waitForExistence(timeout:3),key)
                    XCTAssertTrue(tile.isHittable && pane.contains(tile.frame),key)
                    XCTAssertLessThanOrEqual(tile.frame.maxY,dock.frame.minY,key)
                }
                capture(name+"-page-two")
                tap("previous-metrics")
            }
            XCTAssertEqual(field("id"),id)
            tap("pause")
            tap("finish")
            tap("save")
            tap("close-report")
        }
    }

    func testControlPresetsAndRecording() {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tap("control-only")
        XCTAssertTrue(app.buttons["exit-control"].firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(clock.exists)
        capture("control-only")
        tap("edit-presets")
        let input = app.textFields["preset-input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout:6))
        let error = app.staticTexts["preset-error"].firstMatch
        let save = app.buttons["save-presets"].firstMatch
        input.tap()
        input.typeText("4,")
        input.assertTypedValue("4,")
        XCTAssertFalse(error.exists)
        XCTAssertTrue(save.isEnabled)
        capture("presets-partial")
        save.tap()
        XCTAssertTrue(error.waitForExistence(timeout:4))
        XCTAssertEqual(input.value as? String,"4,")
        capture("presets-invalid")
        input.tap()
        input.typeText(" 8, 12, 18")
        input.assertTypedValue("4, 8, 12, 18")
        XCTAssertFalse(error.exists)
        XCTAssertTrue(save.isEnabled)
        capture("presets-keyboard")
        tap("save-presets")
        XCTAssertFalse(input.exists)
        XCTAssertFalse(app.staticTexts["feedback"].exists)
        checkFirstScreenPresets()
        let eight = visibleButton("preset-8")
        XCTAssertFalse(eight.isSelected)
        XCTAssertGreaterThanOrEqual(eight.frame.width,44)
        XCTAssertGreaterThanOrEqual(eight.frame.height,44)
        capture("presets-saved")
        eight.tap()
        XCTAssertTrue(app.staticTexts["feedback"].firstMatch.waitForExistence(timeout:5))
        let selected = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in eight.isSelected },object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[selected],timeout:5),.completed)
        let four = app.buttons["preset-4"].firstMatch
        XCTAssertFalse(four.isSelected)
        XCTAssertEqual(eight.frame.midY,four.frame.midY,accuracy:1)
        capture("presets-applied")
        tap("start")
        XCTAssertTrue(clock.waitForExistence(timeout:8))
        XCTAssertEqual(field("writes"),"1")
        capture("free-active")
        if app.buttons["next-metrics"].firstMatch.isEnabled {
            tap("next-metrics")
            capture("free-second-page")
        } else {
            XCTAssertTrue(app.descendants(matching:.any)["metric-speed"].firstMatch.isHittable)
        }
        tap("pause")
        tap("finish")
        tap("save")
        let close = app.buttons["close-report"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout:10))
        let original = close.frame
        capture("free-report")
        app.swipeUp()
        capture("free-report-series")
        XCTAssertTrue(close.isHittable)
        XCTAssertEqual(close.frame.midY,original.midY,accuracy:2)
        XCTAssertTrue(app.buttons["record-more"].firstMatch.isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["control-only"].firstMatch.waitForExistence(timeout:8))
        capture("free-report-closed")
        app.terminate()
        app.launch()
        tap("control-only")
        checkFirstScreenPresets()
        let retained = app.buttons["preset-8"].firstMatch
        for _ in 0..<5 where !retained.isHittable { app.swipeUp() }
        XCTAssertTrue(retained.isHittable)
        for level in [4,8,12,18] {
            XCTAssertTrue(app.buttons["preset-\(level)"].firstMatch.exists)
        }
        capture("presets-after-relaunch")
        tap("exit-control")
        XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
    }

    private func checkCompletionNotices() {
        let same = app.staticTexts["completion-same-record"].firstMatch
        let equipment = app.staticTexts["completion-equipment"].firstMatch
        XCTAssertTrue(same.waitForExistence(timeout:4))
        XCTAssertTrue(equipment.waitForExistence(timeout:4))
        let window = app.windows.containing(.button,identifier:"finish-completed").firstMatch
        XCTAssertTrue(window.waitForExistence(timeout:5))
        let bounds = window.frame
        print("COMPLETION_WINDOW",app.frame,bounds)
        // Default text on portrait phones. Check before scrolling the card.
        if bounds.width >= 370 && bounds.width < 500 && bounds.height >= 640 {
            XCTAssertTrue(same.isHittable)
            XCTAssertTrue(equipment.isHittable)
            XCTAssertLessThanOrEqual(same.frame.maxY,equipment.frame.minY)
            let tabs = app.tabBars.firstMatch
            if tabs.exists && tabs.frame.width > tabs.frame.height {
                XCTAssertLessThanOrEqual(equipment.frame.maxY,tabs.frame.minY)
            }
        } else if bounds.width >= 680 && bounds.height >= 860 {
            // In a tall window the two columns should stay together near
            // the center, including after a save error or a relaunch.
            let finish = app.buttons["finish-completed"].firstMatch
            XCTAssertTrue(finish.isHittable)
            XCTAssertTrue(equipment.isHittable)
            XCTAssertLessThan(clock.frame.midX,finish.frame.minX)
            XCTAssertLessThan(abs(clock.frame.midY - bounds.midY),bounds.height * 0.2)
        }
    }

    func testCompletionWaitRecoveryAndManualExtra() {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-shortProgram","-failOneSave"]
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .pad { _ = app.fullScreenForMeasurement() }
        tap("source-1")
        tap("plan-training-test")
        tap("start-plan")
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        let session = field("id")
        XCTAssertNotNil(session)
        Thread.sleep(forTimeInterval:4)
        XCTAssertGreaterThan(Int(field("writes") ?? "0") ?? 0,0)
        let target = app.staticTexts["stage-current-target"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout:4))
        XCTAssertTrue(target.label.hasPrefix("Current target · Level"),target.label)
        capture("plan-auto")
        tap("more")
        let mode = app.switches["automatic"].firstMatch
        reveal(mode)
        XCTAssertEqual(mode.value as? String,"0")
        XCTAssertEqual(target.label,"Current target · Manual control")
        capture("plan-takeover")
        mode.coordinate(withNormalizedOffset:CGVector(dx:0.93,dy:0.5)).tap()
        XCTAssertEqual(mode.value as? String,"1")
        XCTAssertTrue(target.label.hasPrefix("Current target · Level"),target.label)
        let before = Int(field("writes") ?? "-1") ?? -1
        let extra = app.buttons["continue-manual"].firstMatch
        XCTAssertTrue(extra.waitForExistence(timeout:42))
        XCTAssertGreaterThan(Int(field("writes") ?? "0") ?? 0,before)
        XCTAssertEqual(clock.label,"00:00:35")
        capture("plan-complete")
        checkCompletionNotices()
        XCTAssertTrue(app.descendants(matching:.any)["completion-calories"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching:.any)["completion-distance"].firstMatch.exists)
        let frozen = field("point")
        tap("finish-completed")
        let problem = app.descendants(matching:.any)["completion-error"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout:6))
        XCTAssertEqual(field("point"),frozen)
        XCTAssertEqual(field("id"),session)
        XCTAssertEqual(field("running"),"false")
        capture("plan-save-failed")
        checkCompletionNotices()
        app.terminate()
        app.launchArguments.removeAll { $0 == "-failOneSave" }
        app.launch()
        XCTAssertTrue(extra.waitForExistence(timeout:12))
        XCTAssertEqual(clock.label,"00:00:35")
        XCTAssertEqual(field("id"),session)
        capture("plan-recovered")
        checkCompletionNotices()
        tap("continue-manual")
        Thread.sleep(forTimeInterval:3)
        XCTAssertGreaterThan(clock.label,"00:00:35")
        XCTAssertEqual(field("id"),session)
        XCTAssertEqual(field("writes"),"0")
        capture("plan-extra")
        tap("finish")
        tap("save")
        XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:10))
        capture("plan-completed-report")
        tap("close-report")
    }
}
