import XCTest

// Run each permission branch on a separate shared simulator. Do not reset
// another installation's notification preferences.
final class NotificationUITests:XCTestCase {
    private let app = XCUIApplication()
    private let system = XCUIApplication(bundleIdentifier:"com.apple.springboard")
    private func shot(_ name:String) {
        let file = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        file.name = name
        file.lifetime = .keepAlways
        add(file)
    }
    private func tap(_ name:String) {
        let b = app.buttons[name].firstMatch
        for _ in 0..<5 where !b.isHittable { app.swipeUp() }
        XCTAssertTrue(b.waitForExistence(timeout:6),name)
        b.tap()
    }
    private func run(_ allow:Bool) throws {
        continueAfterFailure = false
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages","(en)","-AppleLocale","en_US","-demoFixture","-pipTrace"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout:10))
        tap("Settings")
        let row = app.buttons["setting-notices"].firstMatch
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        let before = row.label+" "+(row.value as? String ?? "")
        print("NOTICE_BEFORE",before)
        if !before.contains("Allowed") && !before.contains("Off in Settings") {
            row.tap()
            let labels = allow ? ["Allow","允许","允許"] : ["Don’t Allow","Don't Allow","不允许","不允許"]
            let choice = system.alerts.buttons.matching(NSPredicate(format:"label IN %@",labels)).firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout:8))
            shot("permission")
            choice.tap()
        }
        Thread.sleep(forTimeInterval:2)
        shot("permission-result")
        let after = row.label+" "+(row.value as? String ?? "")
        print("NOTICE_AFTER",after)
        XCTAssertTrue(after.contains(allow ? "Allowed" : "Off in Settings"))
        tap("Train")
        tap("start")
        let clock = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        Thread.sleep(forTimeInterval:3)
        let initial = clock.label
        let data = clock.value as? String
        print("NOTICE_ORIGINAL",initial,data as Any)
        tap("leave-workout")
        tap("History")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval:5)
        let start = system.coordinate(withNormalizedOffset:CGVector(dx:0.36,dy:0.001))
        start.press(forDuration:0.12,thenDragTo:system.coordinate(withNormalizedOffset:CGVector(dx:0.36,dy:0.86)))
        Thread.sleep(forTimeInterval:2)
        let notification = system.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] 'OpenMOBI' AND (label CONTAINS[c] 'Training' OR label CONTAINS[c] 'Return')")).firstMatch
        if allow {
            XCTAssertTrue(notification.waitForExistence(timeout:5))
            let file = XCTAttachment(screenshot:notification.screenshot())
            file.name = "workout-notification"
            file.lifetime = .keepAlways
            add(file)
            let original = notification.frame
            notification.swipeRight(velocity:.fast)
            if !app.wait(for:.runningForeground,timeout:2), notification.isHittable {
                // SpringBoard may slide the content but leave the ListCell's
                // accessibility frame covering the entire row, including Open.
                let row = notification.frame
                print("NOTICE_SLIDE",original,row)
                let open = system.descendants(matching:.any).matching(NSPredicate(format:"label IN %@",["打开","開啟","Open"]))
                    .allElementsBoundByIndex.first { $0.isHittable && abs($0.frame.midY-row.midY) < 24 && $0.frame.midX < original.midX }
                if let open {
                    open.tap()
                } else {
                    XCTAssertLessThan(abs(row.midY-original.midY),24)
                    system.coordinate(withNormalizedOffset:.zero)
                        .withOffset(CGVector(dx:original.minX+original.width*0.12,dy:row.midY)).tap()
                }
            }
            XCTAssertTrue(app.wait(for:.runningForeground,timeout:10))
        } else {
            XCTAssertFalse(notification.exists)
            XCUIDevice.shared.press(.home)
            app.activate()
            tap("return-workout")
        }
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        Thread.sleep(forTimeInterval:2)
        XCTAssertGreaterThan(clock.label,initial)
        let fields = { (raw:String?) in raw?.split(separator:" ").first { $0.hasPrefix("id=") } }
        XCTAssertNotNil(fields(data))
        XCTAssertEqual(fields(clock.value as? String),fields(data))
        print("NOTICE_RETURN",clock.label,clock.value as Any)
        shot("notification-return")
        tap("finish")
        tap("save")
        tap("close-report")
    }
    func testOpen() throws { try run(true) }
    func testDenied() throws { try run(false) }
}
