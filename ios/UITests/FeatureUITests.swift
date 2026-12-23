import XCTest

class OpenMOBIScenario:XCTestCase {
    let app = XCUIApplication()
    func launch(_ args:[String] = []) {
        continueAfterFailure = false
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages","(en)","-AppleLocale","en_US"]+args
        app.launch()
        XCTAssertTrue(app.buttons["current-user"].firstMatch.waitForExistence(timeout:15))
    }
    func shot(_ name:String) {
        Thread.sleep(forTimeInterval:0.55)
        let file = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        file.name = name
        file.lifetime = .keepAlways
        add(file)
    }
    func locate(_ element:XCUIElement,up:Bool = true) {
        for attempt in 0..<10 {
            var forward = up
            if element.waitForExistence(timeout:1) {
                if element.isHittable { return }
                let bounds = element.frame
                if !bounds.isEmpty { forward = bounds.midY > app.frame.midY }
            }
            // Drags beginning in a text field can move its insertion point
            // instead of scrolling the form. Also try the form margin.
            let x:CGFloat = attempt.isMultiple(of:2) ? 0.04 : 0.42
            let origin = app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:forward ? 0.61 : 0.32))
            let end = app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:forward ? 0.32 : 0.61))
            origin.press(forDuration:0.08,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.25)
        }
        XCTFail("Not visible "+element.description)
    }
    func tap(_ id:String,up:Bool = true) {
        let button = app.buttons[id].firstMatch
        locate(button,up:up)
        XCTAssertTrue(button.isEnabled,id)
        button.tap()
    }
    func fill(_ id:String,_ text:String,empty:Bool = false,keepKeyboard:Bool = false) {
        let field = app.textFields[id].firstMatch
        locate(field)
        let count = empty ? 0 : (field.value as? String ?? "").count
        // These short fixtures fit on one line. Place the insertion point at
        // the end and use software key events, including on decimal keyboards.
        field.coordinate(withNormalizedOffset:CGVector(dx:empty ? 0.5 : 0.92,dy:0.5)).tap()
        // A newly focused field can still be moving above the keyboard.
        if app.keyboards.firstMatch.waitForExistence(timeout:1) {
            Thread.sleep(forTimeInterval:0.4)
        }
        let erase = String(repeating:XCUIKeyboardKey.delete.rawValue,count:count)
        field.typeText(erase+text)
        field.assertTypedValue(text)
        if id == "plan-title" {
            field.typeText("\n")
            let hidden = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:app.keyboards.firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for:[hidden],timeout:5),.completed,id)
        } else if id.hasPrefix("stage-") && !keepKeyboard {
            let done = app.buttons["stage-keyboard-done"].firstMatch
            XCTAssertTrue(done.waitForExistence(timeout:4),id)
            XCTAssertTrue(done.isHittable,id)
            done.tap()
            let closed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:done)
            XCTAssertEqual(XCTWaiter.wait(for:[closed],timeout:5),.completed,id)
        }
    }
    func openStage(_ id:String) {
        tap(id)
        let save = app.buttons["save-stage"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout:8),id)
        let visible = XCTNSPredicateExpectation(predicate:NSPredicate { item,_ in (item as? XCUIElement)?.isHittable == true },object:save)
        XCTAssertEqual(XCTWaiter.wait(for:[visible],timeout:5),.completed,id)
        XCTAssertTrue(app.textFields["stage-target"].firstMatch.waitForExistence(timeout:5),id)
    }
    func cancelConfirmation() {
        let action = app.buttons["Confirm"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout:5))
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.isHittable { cancel.tap() }
        else {
            // Native popovers omit the cancel role, even on some phones.
            let y:CGFloat = action.frame.midY < app.frame.midY ? 0.82 : 0.16
            app.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:y)).tap()
        }
        let hidden = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:action)
        XCTAssertEqual(XCTWaiter.wait(for:[hidden],timeout:4),.completed)
    }
    var user:String { app.buttons["current-user"].firstMatch.label }

}

final class FeatureUITests:OpenMOBIScenario {
    func testCreateValidateSwitchAndUnlock() {
        launch()
        tap("current-user")
        shot("identity-empty")
        tap("user-add")
        tap("profile-next")
        XCTAssertTrue(app.staticTexts["profile-error"].waitForExistence(timeout:4))
        shot("identity-invalid")
        fill("user-name","QA North",empty:true)
        tap("profile-next")
        fill("user-weight","12",empty:true)
        tap("profile-next")
        XCTAssertTrue(app.staticTexts["profile-error"].waitForExistence(timeout:4))
        shot("identity-weight-rejected")
        fill("user-weight","63.5")
        XCTAssertFalse(app.textFields["user-met"].exists)
        tap("user-met-expand")
        fill("user-met","7")
        shot("identity-body")
        tap("profile-next")
        tap("confirm-user")
        XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:8))
        XCTAssertTrue(user.contains("QA North"))
        tap("current-user")
        tap("user-add")
        fill("user-name","QA North",empty:true)
        tap("profile-next")
        XCTAssertTrue(app.staticTexts["profile-error"].waitForExistence(timeout:5))
        shot("identity-duplicate")
        fill("user-name","Second")
        tap("profile-next")
        tap("profile-next")
        tap("confirm-user")
        XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:8))
        XCTAssertTrue(user.contains("Second"))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["current-user"].firstMatch.waitForExistence(timeout:10))
        XCTAssertTrue(user.contains("Second"))
        tap("Settings")
        tap("setting-users")
        shot("identity-reopened")
        tap("Train")
        tap("current-user")
        let north = app.buttons.matching(NSPredicate(format:"label CONTAINS 'QA North'")).firstMatch
        XCTAssertTrue(north.waitForExistence(timeout:6))
        north.tap()
        tap("confirm-user")
        XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout:8))
        XCTAssertTrue(user.contains("QA North"))
        shot("identity-return")
    }

    func testEditPlanStagesAndCancelDraft() {
        launch(["-homeFixture"])
        tap("new-plan")
        fill("plan-title","Intervals")
        shot("editor-name")
        openStage("add-step")
        fill("stage-target","45",keepKeyboard:true)
        shot("editor-stage-keyboard")
        tap("save-stage")
        XCTAssertTrue(app.buttons["stage-1"].waitForExistence(timeout:6))
        tap("stage-actions-1")
        shot("editor-move")
        tap("Move stage up")
        shot("editor-reordered")
        tap("save-plan")
        let mine = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Intervals'")).firstMatch
        locate(mine)
        let id = mine.identifier
        XCTAssertTrue(id.hasPrefix("plan-"))
        shot("editor-saved")
        mine.tap()
        shot("editor-detail")
        tap("Edit")
        fill("plan-title","Do not save")
        tap("Cancel")
        shot("editor-warning")
        tap("Discard")
        app.terminate()
        app.launch()
        tap("source-1")
        fill("plan-search","Intervals",empty:true)
        shot("editor-query-keyboard")
        app.typeText("\n")
        let reopened = app.buttons[id].firstMatch
        locate(reopened)
        XCTAssertTrue(reopened.label.contains("Intervals"))
        shot("editor-reopened")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"label CONTAINS 'Do not save'")).firstMatch.exists)
    }

    func testSampleLifecycleAndFilteredHistory() {
        launch(["-homeFixture"])
        func expand() {
            tap("Devices")
            let row = app.descendants(matching:.any).matching(NSPredicate(format:"identifier == 'dataset-options' OR label == 'Load built-in demo data'")).firstMatch
            locate(row)
            if !app.buttons["debug-load-samples"].firstMatch.exists { row.tap() }
            locate(app.buttons["debug-load-samples"].firstMatch)
        }
        func wait(_ value:Int) {
            let count = app.staticTexts["dataset-count"].firstMatch
            let matcher = NSPredicate(format:"label CONTAINS %@", "· \(value) built-in recordings")
            let expected = XCTNSPredicateExpectation(predicate:matcher,object:count)
            let free = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["debug-load-samples"].firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for:[expected,free],timeout:180),.completed)
        }
        expand()
        shot("samples-empty")
        tap("debug-load-samples")
        shot("samples-loading")
        wait(780)
        shot("samples-loaded")
        tap("debug-load-samples")
        wait(780)
        shot("samples-repeated")
        tap("debug-view-samples")
        XCTAssertTrue(app.buttons["history-owner"].firstMatch.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["history-requested-range"].firstMatch.waitForExistence(timeout:5))
        shot("samples-history")
        XCTAssertTrue(user.contains("QA Backup"))
        tap("history-search")
        fill("history-query","Dumbbell",empty:true)
        app.typeText("\n")
        shot("samples-query")
        let row = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'record-'")).firstMatch
        locate(row)
        row.tap()
        shot("samples-report")
        app.terminate()
        app.launch()
        expand()
        wait(780)
        tap("debug-clear-samples")
        shot("samples-preview")
        cancelConfirmation()
        wait(780)
        tap("debug-clear-samples")
        tap("Confirm")
        wait(0)
        shot("samples-cleared")
        tap("Train")
        XCTAssertTrue(user.contains("QA Backup"))
        XCTAssertTrue(app.buttons["connect"].exists)
    }
}

extension FeatureUITests {
    private func back() {
        let button = app.navigationBars.buttons.element(boundBy:0)
        XCTAssertTrue(button.waitForExistence(timeout:5))
        button.tap()
    }
    private func toggle(_ identifier:String,was:String) {
        let item = app.switches[identifier].firstMatch
        locate(item)
        XCTAssertEqual(item.value as? String,was)
        item.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.5)).tap()
        XCTAssertEqual(item.value as? String,was == "1" ? "0" : "1")
    }
    func testDiagnosticFileAndCancel() {
        launch(["-offlineFixture"])
        tap("Settings")
        tap("setting-diagnostics")
        let details = app.buttons.matching(NSPredicate(
            format:"identifier == 'diagnostic-details' OR label BEGINSWITH 'Connection details'")).firstMatch
        locate(details)
        XCTAssertFalse(app.staticTexts["eq-counts"].exists)
        details.tap()
        for key in ["eq-counts","hr-counts"] {
            let counts = app.staticTexts[key].firstMatch
            locate(counts)
            XCTAssertEqual(counts.label,"Received 0 packets · parsed 0")
        }
        shot("diagnostics-channels")
        for saving in [false,true] {
            tap("export-diagnostics",up:false)
            let save = app.buttons["Save"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout:15))
            if !saving {
                shot("diagnostics-cancel")
                app.buttons["Cancel"].firstMatch.tap()
                XCTAssertTrue(app.buttons["export-diagnostics"].firstMatch.waitForExistence(timeout:8))
                XCTAssertFalse(app.alerts.firstMatch.exists)
                continue
            }
            // Only use the local simulator file provider. Never replace a file.
            let local = app.descendants(matching:.any).matching(
                NSPredicate(format:"label == 'On My iPhone' OR label == 'On My iPad'")).firstMatch
            XCTAssertTrue(local.exists)
            print("DIAGNOSTICS_LOCAL log start",Date().timeIntervalSince1970)
            shot("diagnostics-save")
            save.tap()
            let done = app.alerts.firstMatch
            XCTAssertTrue(done.waitForExistence(timeout:12))
            XCTAssertTrue(done.staticTexts["Saved"].exists)
            print("DIAGNOSTICS_LOCAL log end",Date().timeIntervalSince1970)
            shot("diagnostics-done")
            done.buttons["Close"].firstMatch.tap()
        }
    }
    func testSettingsLogsAndOfflineUpdates() {
        launch(["-offlineFixture"])
        tap("Settings")
        shot("shared-settings")
        tap("setting-diagnostics")
        shot("troubleshoot")
        toggle("packet-logging",was:"1")
        app.terminate()
        app.launch()
        tap("Settings")
        tap("setting-diagnostics")
        toggle("packet-logging",was:"0")
        locate(app.buttons["export-diagnostics"].firstMatch)
        shot("capture-steps")
        tap("clear-diagnostics")
        shot("clear-cancel")
        cancelConfirmation()
        tap("clear-diagnostics")
        let confirm = app.buttons["confirm-clear-logs"].firstMatch
        if confirm.waitForExistence(timeout:2) { confirm.tap() } else { tap("Confirm") }
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout:5))
        shot("logs-cleared")
        app.alerts.firstMatch.buttons.firstMatch.tap()
        back()
        tap("setting-about")
        shot("about")
        tap("check-updates")
        XCTAssertTrue(app.staticTexts["Could not check GitHub. Offline training is unaffected."].firstMatch.waitForExistence(timeout:8))
        shot("offline")
        app.swipeUp()
        shot("local-privacy")
    }
    func testFavoritesSearchAndLastMatchingPlan() {
        launch(["-demoFixture"])
        let star = "favorite-warmup_elliptical"
        tap(star)
        tap("source-2",up:false)
        let card = app.buttons["plan-warmup_elliptical"].firstMatch
        locate(card)
        shot("favorite-one")
        tap("plan-duration",up:false)
        let length = app.buttons["length-1"].firstMatch
        if length.waitForExistence(timeout:2) { length.tap() } else { tap("Under 20 min") }
        fill("plan-search","not-a-workout",empty:true)
        shot("favorite-query-keyboard")
        app.typeText("\n")
        shot("favorite-query")
        let reset = app.buttons["reset-plans"].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout:5))
        if !reset.isHittable { app.swipeUp() }
        XCTAssertTrue(reset.isHittable)
        XCTAssertFalse(card.exists)
        shot("favorite-no-match")
        reset.tap()
        locate(card)
        app.terminate()
        app.launch()
        tap("source-2")
        locate(card)
        shot("favorite-reopened")
        tap(star)
        locate(reset)
        XCTAssertFalse(card.exists)
        shot("favorite-last-removed")
        reset.tap()
        locate(card)
    }
    func testMonitorMeterOrderCancelAndRecordingPage() {
        launch(["-demoFixture"])
        tap("control-only")
        tap("edit-metrics")
        tap("add-metric-duration")
        tap("earlier-duration",up:false)
        shot("control-meters-draft")
        tap("cancel-metrics")
        XCTAssertTrue(app.buttons["edit-metrics"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(app.descendants(matching:.any)["metric-duration"].firstMatch.exists)
        tap("edit-metrics")
        tap("add-metric-duration")
        tap("earlier-duration",up:false)
        tap("add-metric-distance")
        tap("save-metrics")
        let tiles = app.descendants(matching:.any)
        let duration = tiles["metric-duration"].firstMatch
        locate(duration)
        XCTAssertEqual(duration.value as? String,"Not recording")
        shot("control-custom-one")
        duration.swipeLeft()
        let distance = tiles["metric-distance"].firstMatch
        XCTAssertTrue(distance.waitForExistence(timeout:5))
        shot("control-custom-two")
        tap("start")
        XCTAssertTrue(app.staticTexts["elapsed"].firstMatch.waitForExistence(timeout:8))
        Thread.sleep(forTimeInterval:3)
        XCTAssertTrue(distance.exists)
        XCTAssertEqual(app.staticTexts["metric-page"].firstMatch.label,"2/2")
        shot("record-custom-two")
        tap("previous-metrics")
        XCTAssertNotEqual(duration.value as? String,"Not recording")
        tap("finish")
        tap("save")
        tap("close-report")
    }

    func testDisplayModesAndLimits() {
        launch(["-demoFixture"])
        tap("Settings")
        tap("setting-display")
        tap("settings-metrics-training")
        let help = app.descendants(matching:.any)["metric-instructions"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout:6))
        for part in ["12","arrows","Swipe","≈","—"] {
            XCTAssertTrue(help.label.contains(part),help.label)
        }
        shot("training-order")
        tap("add-metric-resistance")
        let remove = app.buttons["remove-metric-resistance"].firstMatch
        locate(remove,up:false)
        shot("training-add-level")
        tap("save-metrics")
        XCTAssertFalse(app.switches["settings-hide-heart"].exists)
        XCTAssertFalse(app.switches["settings-rotate"].exists)
        tap("Expanded")
        tap("settings-metrics-compact")
        let add = app.buttons["add-metric-heart_rate"].firstMatch
        locate(add)
        XCTAssertFalse(add.isEnabled)
        shot("two-only")
        tap("remove-metric-resistance",up:false)
        XCTAssertFalse(app.buttons["remove-metric-duration"].firstMatch.isEnabled)
        locate(add)
        XCTAssertTrue(add.isEnabled)
        add.tap()
        tap("save-metrics")
        tap("settings-metrics-expanded")
        tap("remove-metric-distance")
        tap("remove-metric-speed")
        tap("add-metric-duration")
        tap("add-metric-speed")
        let extra = app.buttons["add-metric-distance"].firstMatch
        locate(extra)
        XCTAssertFalse(extra.isEnabled)
        tap("earlier-speed",up:false)
        shot("six-in-two-pages")
        tap("save-metrics")
        app.terminate()
        app.launch()
        tap("Settings")
        tap("setting-display")
        let expanded = app.buttons["Expanded"].firstMatch
        locate(expanded)
        XCTAssertTrue(expanded.isSelected)
        XCTAssertFalse(app.switches["settings-rotate"].exists)
        XCTAssertFalse(app.switches["settings-hide-heart"].exists)
        shot("metrics-reopened")
        tap("settings-metrics-expanded")
        let speed = app.buttons["remove-metric-speed"].firstMatch
        let duration = app.buttons["remove-metric-duration"].firstMatch
        locate(duration)
        XCTAssertTrue(speed.exists)
        XCTAssertLessThan(speed.frame.midY,duration.frame.midY)
        shot("six-reopened")
        tap("cancel-metrics")
        tap("settings-metrics-training",up:false)
        locate(remove)
    }
}

// Requires Device Hub and an actual cover display. Exercise a live draft
// while the numeric keyboard is up, including full and partial transitions.
final class DuoEditorUITests: OpenMOBIScenario {
    // On the inner display the plan is a centered sheet. A drag from
    // the edge of the application never reaches its scroll view.
    private func revealInPlan(_ id:String) {
        let row = app.buttons[id].firstMatch
        let save = app.buttons["save-plan"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout:8))
        for _ in 0..<8 {
            if row.waitForExistence(timeout:0.5),row.isHittable { return }
            let anchor = save.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
            let start = anchor.withOffset(CGVector(dx:-100,dy:380))
            let end = anchor.withOffset(CGVector(dx:-100,dy:110))
            start.press(forDuration:0.08,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.25)
        }
        XCTAssertTrue(row.isHittable,id)
    }

    func testDuoEditingAcrossDisplays() {
        XCUIDevice.shared.orientation = .portrait
        launch(["-homeFixture"])
        tap("new-plan")
        fill("plan-title","Intervals")
        revealInPlan("add-step")
        openStage("add-step")
        fill("stage-target","45",keepKeyboard:true)
        let target = app.textFields["stage-target"].firstMatch
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:5))
        var closed = [CGFloat](), open = [CGFloat]()
        for n in [0,2,4,6,8,10] {
            print("POSTURE editing",n,"target")
            Thread.sleep(forTimeInterval:5)
            let size = app.frame.size
            let width = min(size.width,size.height)
            print("DRAFT_SIZE",n,size,"keyboard",app.keyboards.firstMatch.exists)
            if n == 0 || n == 8 { closed.append(width) }
            if n == 2 || n == 10 { open.append(width) }
            XCTAssertTrue(target.waitForExistence(timeout:6))
            XCTAssertEqual(target.value as? String,"45")
            XCTAssertTrue(app.buttons["save-stage"].firstMatch.isHittable)
            shot("editing-"+String(n))
        }
        XCTAssertGreaterThan(open.min() ?? 0,closed.max() ?? 0)
        tap("save-stage")
        revealInPlan("stage-1")
        XCTAssertTrue(app.buttons["stage-1"].firstMatch.waitForExistence(timeout:6))
        tap("save-plan")
        app.terminate()
        app.launch()
        tap("source-1")
        let mine = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Intervals'"))
        locate(mine.firstMatch)
        XCTAssertEqual(mine.count,1)
        mine.firstMatch.tap()
        tap("Edit")
        let title = app.textFields["plan-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout:6))
        XCTAssertEqual(title.value as? String,"Intervals")
        revealInPlan("stage-1")
        openStage("stage-1")
        XCTAssertEqual(target.value as? String,"45")
        shot("reopened-stage")
    }
}
