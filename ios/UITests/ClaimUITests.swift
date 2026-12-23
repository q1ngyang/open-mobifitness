import XCTest

// Open the same isolated legacy ZIP as the Android UI run. No assigned owner
// and no selected profile until the two independent confirmations below.
final class ClaimUITests:OpenMOBIScenario {
    private let id = "43215767-f45a-42b2-8723-120ead09caf6"
    private let profileName = "Mira · 跑步"
    private var person:XCUIElement {
        app.buttons.matching(NSPredicate(format:"label CONTAINS %@",profileName)).firstMatch
    }
    private func expect(_ id:String,_ values:String...) {
        let row = app.descendants(matching:.any).matching(identifier:id).firstMatch
        locate(row)
        let spoken = row.label+" "+(row.value as? String ?? "")
        print("CLAIM",id,spoken)
        for value in values { XCTAssertTrue(spoken.contains(value),spoken+" missing "+value) }
    }
    func testUnassignedRecordingAndRetainedPlan() {
        launch(["-claimFixture"])
        XCTAssertFalse(user.contains(profileName))
        tap("Settings")
        tap("setting-users")
        expect("claim-records","1")
        shot("14-users")
        for cancel in [true,false] {
            tap("claim-records")
            let next = app.buttons["claim-next"].firstMatch
            XCTAssertTrue(next.waitForExistence(timeout:5))
            XCTAssertFalse(next.isEnabled)
            locate(person)
            person.tap()
            if cancel { shot("16-target") }
            tap("claim-next")
            expect("claim-preview","Assign this recording to "+profileName+"?")
            if cancel {
                shot("17-preview")
                tap("claim-cancel")
                expect("claim-records","1")
                shot("18-cancel")
            } else { tap("claim-confirm") }
        }
        locate(app.buttons["remove-user-"+id].firstMatch)
        XCTAssertFalse(app.buttons["claim-records"].firstMatch.exists)
        shot("22-assigned")
        tap("remove-user-"+id)
        expect("removal-summary","Recordings (1)","Personal plans (2)")
        XCTAssertFalse(app.switches["acknowledge-removal"].firstMatch.exists)
        shot("23-remove")
        tap("remove-confirm")
        let use = app.buttons["confirm-user"].firstMatch
        XCTAssertTrue(use.waitForExistence(timeout:8))
        XCTAssertFalse(use.isEnabled)
        shot("25-unselected")
        tap("picker-cancel")
        let retired = app.descendants(matching:.any).matching(
            NSPredicate(format:"identifier == 'removed-users' OR label BEGINSWITH 'Removed users'")).firstMatch
        locate(retired)
        retired.tap()
        locate(app.buttons["restore-user-"+id].firstMatch)
        shot("27-removed")
        tap("restore-user-"+id)
        locate(app.buttons["remove-user-"+id].firstMatch)
        shot("28-restored")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["current-user"].firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(user.contains(profileName))
        tap("current-user")
        locate(person)
        XCTAssertTrue(person.label.contains("61.5"),person.label)
        shot("30-picker")
        person.tap()
        tap("confirm-user")
        let current = app.buttons["current-user"].firstMatch
        let chosen = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@",profileName),object:current)
        XCTAssertEqual(XCTWaiter.wait(for:[chosen],timeout:6),.completed)
        expect("today","1","6","0.1","mi")
        shot("32-home")
        tap("History")
        let rows = app.buttons.matching(NSPredicate(format:"identifier MATCHES 'record-[0-9A-F-]{36}'"))
        locate(rows.firstMatch)
        XCTAssertEqual(rows.count,1)
        XCTAssertEqual(rows.firstMatch.identifier,"record-DA8F8119-7FBA-3070-BDDF-C8DD45CF4F5D")
        shot("33-history")
        tap("Train")
        let picker = app.descendants(matching:.any).matching(identifier:"plan-equipment").firstMatch
        locate(picker)
        picker.tap()
        tap("Rower")
        tap("source-1")
        expect("plan-rowingPair037","Rudern, 划船")
        shot("37-personal")
        tap("plan-rowingPair037")
        locate(app.buttons["Edit"].firstMatch)
        shot("38-plan")
        tap("Edit")
        expect("plan-rate-lower","21")
        expect("plan-heart-upper","141")
        shot("39-editor")
        tapListRow("stage-actions-0",footer:50)
        tap("Remove stage")
        expect("stage-0","Easy recovery","45")
        XCTAssertFalse(app.buttons["stage-1"].firstMatch.exists)
        tapListRow("stage-actions-0",footer:50)
        for title in ["Remove stage","Move stage up","Move stage down"] {
            let action = app.buttons[title].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout:4),title)
            XCTAssertFalse(action.isEnabled,title)
        }
        shot("45-disabled")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.09,dy:0.18)).tap()
        tap("Cancel")
        shot("46-cancel")
        tap("Keep editing")
        expect("stage-0","Easy recovery")
        tap("Cancel")
        tap("Discard")
        tap("plan-rowingPair037")
        tap("Edit")
        expect("stage-0","32","Custom","Off")
        expect("stage-1","Easy recovery","45")
        shot("53-both")
    }
}
