import XCTest
import UIKit

final class HomeUITests: XCTestCase {
    private func capture(_ name:String) {
        Thread.sleep(forTimeInterval:0.75)
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testColdTabsAndRecording() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages","(en)","-AppleLocale","en_US","-homeFixture"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        func press(_ key:String) {
            let button = app.buttons[key].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:10),key)
            for _ in 0..<5 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable,key)
            button.tap()
        }
        XCTAssertTrue(app.buttons["connect"].firstMatch.waitForExistence(timeout:15))
        XCTAssertEqual(app.buttons.matching(identifier:"connect").count,1)
        func checkHome(_ name:String) {
            if UIDevice.current.userInterfaceIdiom == .pad {
                capture(name+"-initial")
                _ = app.fullScreenForMeasurement(anchor:"connect")
                // Dismiss the system hidden-windows notice with a tap
                // on a noninteractive title, preserving scroll position.
                let title = app.staticTexts["Free training"].firstMatch
                let button = app.buttons["connect"].firstMatch
                XCTAssertTrue(title.isHittable)
                let position = button.frame.midY
                title.tap()
                XCTAssertTrue(button.isHittable)
                XCTAssertEqual(button.frame.midY,position,accuracy:1)
            }
            capture(name)
        }
        checkHome("01-home")
        press("History")
        capture("02-history")
        press("Devices")
        capture("03-devices")
        XCTAssertEqual(app.buttons.matching(identifier:"scan").count,1)
        press("Settings")
        capture("04-settings")
        press("Train")
        press("today")
        capture("05-today")
        press("Train")
        press("favorite-warmup_elliptical")
        press("source-2")
        capture("06-favorite")
        press("plan-warmup_elliptical")
        capture("07-detail")
        press("start-plan")
        capture("08-connect")
        let toggle = app.switches["demo"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout:8))
        for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String,"0")
        // SwiftUI exposes the entire row. On a wide iPad the last ten
        // percent extends well beyond the switch's actual touch target.
        toggle.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
            .withOffset(CGVector(dx:-28,dy:0)).tap()
        XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
        capture("09-demo")
        press("Devices")
        XCTAssertTrue(app.descendants(matching:.any)["demo-machine"].firstMatch.waitForExistence(timeout:5))
        capture("09-demo-picker")
        press("Train")
        capture("10-connected")
        press("start")
        capture("11-confirm")
        press("confirm-user")
        XCTAssertTrue(app.staticTexts["elapsed"].firstMatch.waitForExistence(timeout:12))
        capture("12-training")
        let start = app.staticTexts["elapsed"].firstMatch.label
        press("leave-workout")
        press("History")
        capture("13-banner")
        press("return-workout")
        XCTAssertGreaterThan(app.staticTexts["elapsed"].firstMatch.label,start)
        press("pause")
        capture("14-pause")
        press("finish")
        press("save")
        XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:10))
        capture("15-report")
        press("close-report")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["connect"].firstMatch.waitForExistence(timeout:12))
        press("source-2")
        XCTAssertTrue(app.buttons["plan-warmup_elliptical"].firstMatch.waitForExistence(timeout:5))
        checkHome("16-reopened")
    }
}
