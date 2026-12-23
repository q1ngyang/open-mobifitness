import XCTest

/// Read only the isolated two-profile Room export. No device or live account.
final class MatchedUITests: OpenMOBIScenario {
    private func row(_ name:String) -> XCUIElement { app.descendants(matching:.any)[name].firstMatch }
    private func check(_ id:String,_ values:[String],up:Bool = true) {
        let item = row(id)
        locate(item,up:up)
        let spoken = item.label+" "+(item.value as? String ?? "")
        print("MATCHED",id,spoken)
        for value in values { XCTAssertTrue(spoken.contains(value),spoken+" missing "+value) }
    }
    private func choose(_ id:String,_ text:String,up:Bool = true) {
        let item = row(id)
        locate(item,up:up)
        item.tap()
        let option = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",text)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout:6),text)
        let ready = XCTNSPredicateExpectation(predicate:NSPredicate { item,_ in
            guard let button = item as? XCUIElement else { return false }
            return !button.frame.isEmpty && button.isHittable
        },object:option)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:5),.completed,text)
        if text == "Systemeinstellung" { shot("12-system-language") }
        option.tap()
    }
    private func switchProfile(_ name:String) {
        tap("current-user")
        let choice = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",name)).firstMatch
        locate(choice)
        choice.tap()
        tap("confirm-user")
        let current = app.buttons["current-user"].firstMatch
        let changed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@",name),object:current)
        XCTAssertEqual(XCTWaiter.wait(for:[changed],timeout:6),.completed)
    }

    func testSixMachineDayAndReturn() {
        launch(["-matchedFixture"])
        XCTAssertTrue(user.contains("小林"))
        shot("01-home")
        check("today",["120","960","6","—","km"])
        tap("today")
        shot("02-today")
        let ids = ["c397c7ce-f9c7-32ce-a31f-224ee1402cce","8bece1f5-d66e-37ab-909d-3351349c3386",
                   "c5062820-6c72-3c5a-a3e8-0e72dd6a4c0d","037048ca-b66c-3611-a1e6-6e584f88c294",
                   "4cf1a5d8-3042-3cf9-b78e-6bf2d72aa6b4","00e047d4-c4d2-3f56-91c0-48498a8b49fc"]
        for id in ids { locate(app.buttons["record-"+id.uppercased()].firstMatch) }
        shot("03-entries")
        tap("record-"+ids.last!.uppercased())
        check("record-current-owner",["小林"])
        check("report-distance",["3.2"])
        shot("04-elliptical")
        tap("Devices")
        shot("05-devices")
        XCTAssertEqual(app.buttons.matching(identifier:"scan").count,1)
        tap("Settings")
        shot("06-settings")
        tap("setting-users")
        shot("07-users")
        tap("Train")
        switchProfile("小夏")
        check("today",["0","0.0","km"])
        shot("08-no-records")
        switchProfile("小林")
        check("today",["120","960","6","—"])
        shot("09-return")
    }

    // Mirror the Android cold launch and the two independent personal choices
    // without first changing the profile's MET or the shared display language.
    func testPersonalSettingsAcrossRelaunchAndSwitch() {
        launch(["-matchedFixture"])
        check("today",["120","960","6","—","km"])
        shot("pair-01-home")
        tap("Settings")
        check("setting-theme",["Light"])
        check("setting-units",["Metric"])
        shot("pair-02-settings")
        tap("edit-current")
        let weight = app.textFields["user-weight"].firstMatch
        locate(weight)
        XCTAssertEqual(weight.value as? String,"65")
        shot("pair-03-profile")
        tap("Cancel")
        check("setting-theme",["Light"])
        shot("pair-04-return")
        choose("setting-theme","Dark")
        check("setting-theme",["Dark"])
        shot("pair-06-dark")
        choose("setting-units","Imperial")
        check("setting-units",["Imperial"])
        shot("pair-08-imperial")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["current-user"].firstMatch.waitForExistence(timeout:12))
        XCTAssertTrue(user.contains("小林"))
        check("today",["120","960","6","—","mi"])
        shot("pair-09-restart")
        tap("Settings")
        check("setting-theme",["Dark"])
        check("setting-units",["Imperial"])
        shot("pair-10-settings")
        switchProfile("小夏")
        check("setting-theme",["System default"])
        check("setting-units",["Metric"])
        shot("pair-13-east")
        switchProfile("小林")
        check("setting-theme",["Dark"])
        check("setting-units",["Imperial"])
        shot("pair-17-north")
        choose("setting-units","Metric")
        check("setting-units",["Metric"])
        shot("pair-20-metric")
        choose("setting-theme","Light")
        check("setting-theme",["Light"])
        check("setting-units",["Metric"])
        shot("pair-22-reset")
    }

    func testPersonalAppearanceUnitsAndSharedLanguage() {
        launch(["-matchedFixture"])
        tap("Settings")
        check("setting-theme",["Light"])
        check("setting-units",["Metric"])
        tap("edit-current")
        XCTAssertTrue(app.textFields["user-weight"].waitForExistence(timeout:8))
        XCTAssertEqual(app.textFields["user-weight"].firstMatch.value as? String,"65")
        XCTAssertTrue(app.textFields["user-name"].firstMatch.exists)
        shot("10-profile")
        tap("user-met-expand")
        fill("user-met","6")
        tap("profile-next")
        choose("setting-theme","Dark")
        choose("setting-units","Imperial")
        check("setting-theme",["Dark"])
        check("setting-units",["Imperial"])
        shot("11-dark-imperial")
        choose("setting-language","Deutsch")
        XCTAssertTrue(app.buttons["Optionen"].firstMatch.waitForExistence(timeout:6))
        check("setting-identity",["Vor jeder neuen Aufzeichnung"],up:false)
        check("setting-theme",["Dunkel"],up:false)
        shot("12-german")
        switchProfile("小夏")
        XCTAssertTrue(app.buttons["Optionen"].firstMatch.waitForExistence(timeout:6))
        check("setting-theme",["Systemeinstellung"],up:false)
        check("setting-units",["Metrisch"],up:false)
        shot("12-german-independent")
        check("setting-language",["Deutsch"])
        choose("setting-language","Systemeinstellung")
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout:6))
        check("setting-theme",["System default"],up:false)
        check("setting-units",["Metric"],up:false)
        shot("13-independent")
        switchProfile("小林")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["current-user"].firstMatch.waitForExistence(timeout:12))
        XCTAssertTrue(user.contains("小林"))
        check("today",["120","960","mi"])
        shot("14-dark-restart")
        tap("Settings")
        check("setting-theme",["Dark"])
        check("setting-units",["Imperial"])
        tap("edit-current")
        tap("user-met-expand")
        let met = app.textFields["user-met"].firstMatch
        locate(met)
        XCTAssertEqual(met.value as? String,"6")
        shot("15-met-restart")
    }
}
