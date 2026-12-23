import XCTest

final class DeviceUITests:OpenMOBIScenario {
    private let cycle = "00000000-0000-4000-8000-000000000001"
    private let band = "00000000-0000-4000-8000-000000000002"
    private var scan:XCUIElement { app.buttons["scan"].firstMatch }

    func testEmptyResultsCancelRateLimitAndHelp() {
        launch(["-emptyScanFixture"])
        tap("Devices")
        XCTAssertTrue(scan.waitForExistence(timeout:10))
        XCTAssertEqual(app.buttons.matching(identifier:"scan").count,1)
        shot("disconnected")
        let start = ProcessInfo.processInfo.systemUptime
        for i in 0..<4 {
            tap("scan")
            XCTAssertEqual(scan.label,"Stop")
            if i == 0 { shot("browsing") }
            tap("scan")
            XCTAssertEqual(scan.label,"Find nearby devices")
        }
        tap("scan")
        let state = app.staticTexts["equipment-state"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout:5))
        XCTAssertEqual(state.label,"Scanning is too frequent. Wait 30 seconds, then try again.")
        shot("throttled")
        Thread.sleep(forTimeInterval:max(0,32-(ProcessInfo.processInfo.systemUptime-start)))
        tap("scan")
        XCTAssertEqual(scan.label,"Stop")
        shot("retry")
        let stopped = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == 'Find nearby devices'"),object:scan)
        XCTAssertEqual(XCTWaiter.wait(for:[stopped],timeout:15),.completed)
        let empty = app.staticTexts["discovery-result"].firstMatch
        locate(empty)
        XCTAssertEqual(empty.label,"No devices found yet")
        shot("empty")
        tap("connection-help")
        let diagnostics = app.buttons["open-diagnostics"].firstMatch
        locate(diagnostics)
        shot("help")
        diagnostics.tap()
        XCTAssertTrue(app.switches["packet-logging"].firstMatch.waitForExistence(timeout:8))
        shot("diagnostics")
    }

    func testSavedDevicesRemainLocalAndRoleSpecific() {
        launch(["-emptyScanFixture","-savedFixture"])
        tap("Devices")
        locate(app.buttons["note-"+cycle].firstMatch)
        shot("saved")
        XCTAssertFalse(app.buttons["reconnect-02:00:00:00:00:03"].exists)
        tap("note-"+cycle)
        fill("device-note","Studio",empty:true)
        shot("rename")
        tap("Confirm")
        XCTAssertTrue(app.staticTexts["Studio"].firstMatch.waitForExistence(timeout:8))
        app.terminate()
        app.launch()
        tap("Devices")
        XCTAssertTrue(app.staticTexts["Studio"].firstMatch.waitForExistence(timeout:8))
        shot("saved-restart")
        let help = app.staticTexts["Connection can take up to 90 seconds. You can cancel and try again."].firstMatch
        let equipment = app.staticTexts["equipment-state"].firstMatch
        let pulse = app.staticTexts["pulse-state"].firstMatch
        let cancelled = "Connection cancelled. You can reconnect when ready."
        tap("reconnect-"+cycle)
        locate(equipment,up:false)
        XCTAssertEqual(equipment.label,"Searching for your device…")
        XCTAssertTrue(help.exists)
        shot("equipment-scan")
        tap("cancel-equipment",up:false)
        XCTAssertEqual(equipment.label,cancelled)
        shot("equipment-cancelled")
        tap("reconnect-"+band)
        locate(pulse,up:false)
        XCTAssertEqual(pulse.label,"Searching for your device…")
        XCTAssertTrue(help.exists)
        shot("band-scan")
        tap("cancel-pulse",up:false)
        XCTAssertEqual(pulse.label,cancelled)
        shot("band-cancelled")
        tap("reconnect-"+band)
        let failure = XCTNSPredicateExpectation(predicate:NSPredicate(
            format:"label == %@", "Connection interrupted or failed. Check the device and try again."),object:pulse)
        XCTAssertEqual(XCTWaiter.wait(for:[failure],timeout:16),.completed)
        XCTAssertFalse(app.buttons["cancel-pulse"].exists)
        shot("band-failed")
        locate(equipment,up:false)
        XCTAssertEqual(equipment.label,cancelled)
        tap("Train")
        let connection = app.buttons["connection"].firstMatch
        locate(connection)
        XCTAssertTrue(connection.label.contains("Studio"))
        XCTAssertTrue(connection.label.contains("Disconnected"))
        XCTAssertTrue(app.buttons["connect"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["start"].exists)
        shot("named-disconnected")
        connection.tap()
        tap("note-"+cycle,up:false)
        tap("forget-device")
        shot("removal")
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout:5))
        cancel.tap()
        tap("forget-device")
        tap("confirm-forget-device")
        // The list preserves the scroll position of the removed row. Reveal
        // the top before checking the scan action and remaining equipment.
        locate(scan,up:false)
        XCTAssertEqual(app.buttons.matching(identifier:"scan").count,1)
        locate(app.buttons["note-02:00:00:00:00:03"].firstMatch)
        XCTAssertFalse(app.buttons["note-"+cycle].exists)
        locate(app.buttons["note-"+band].firstMatch)
        shot("remaining")
        tap("Train")
        XCTAssertTrue(app.buttons["connect"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(connection.exists)
        shot("forgotten-equipment")
    }
}

extension DeviceUITests {
    func testLevelStatusSurvivesTabChange() {
        launch(["-demoFixture","-delayedFeedback","-pipTrace"])
        tap("control-only")
        tap("more")
        tap("leave-workout")
        let status = app.staticTexts["feedback"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout:8))
        XCTAssertTrue(status.label.contains("Target 7"))
        shot("device-feedback")
        let wait = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS 'Unconfirmed'"),object:status)
        XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:8),.completed)
        let hint = app.staticTexts["feedback-hint"].firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout:3))
        XCTAssertTrue(hint.label.contains("pedaling gently"))
        shot("device-unconfirmed")
        tap("return-workout")
        XCTAssertTrue(status.waitForExistence(timeout:7))
        XCTAssertTrue(status.label.contains("Target 7"))
        tap("exit-control")
    }
}
