import XCTest

#if !DEBUG
// Used only by the Release simulator scheme. The empty installation check
// happens in build.sh before Xcode deploys the app.
final class OrdinaryUITests:OpenMOBIScenario {
    func testColdLaunchIgnoresTestArguments() {
        launch(["-demoFixture","-mbepFixture","-ownerFixture","-browserFixture"])
        XCTAssertTrue(app.buttons["connect"].firstMatch.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["start"].firstMatch.exists)
        XCTAssertFalse(user.contains("QA"))
        shot("plain-train")
        tap("Devices")
        let find = app.buttons.matching(identifier:"scan")
        XCTAssertTrue(find.firstMatch.waitForExistence(timeout:8))
        XCTAssertEqual(find.count,1)
        XCTAssertFalse(app.switches["demo"].firstMatch.exists)
        XCTAssertFalse(app.buttons["debug-load-samples"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching:.any)["demo-machine"].firstMatch.exists)
        shot("plain-devices")
        tap("Settings")
        shot("plain-settings")
        tap("History")
        let empty = app.staticTexts["history-empty"].firstMatch
        locate(empty)
        XCTAssertFalse(app.buttons["history-reset"].firstMatch.exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format:"identifier MATCHES 'record-[0-9A-F-]{36}'")).count,0)
        shot("plain-history")
        app.terminate()
        app.launchArguments = ["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launchEnvironment = [:]
        app.launch()
        XCTAssertTrue(app.buttons["connect"].firstMatch.waitForExistence(timeout:12))
        shot("plain-restart")
    }
}
#endif
