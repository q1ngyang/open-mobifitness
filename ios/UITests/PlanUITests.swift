import XCTest

extension OpenMOBIScenario {
    // A partially visible list row can report isHittable while its centre
    // belongs to the tab bar or a pinned action. Scroll from the form margin so
    // the gesture also works alongside number fields.
    func tapListRow(_ id:String,footer:CGFloat = 104) {
        let action = app.buttons[id].firstMatch
        for _ in 0..<10 {
            var down = false
            if action.waitForExistence(timeout:0.6) {
                let box = action.frame
                down = !box.isEmpty && box.midY < app.frame.minY+122
                if !box.isEmpty && !down && box.midY < app.frame.maxY-footer && action.isHittable {
                    XCTAssertTrue(action.isEnabled,id)
                    print("PLAN_ACTION",id,box)
                    action.tap()
                    return
                }
            }
            let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.04,dy:down ? 0.32 : 0.64))
            let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.04,dy:down ? 0.64 : 0.32))
            start.press(forDuration:0.08,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.25)
        }
        shot("unreachable-"+id)
        XCTFail("Unreachable "+id+" "+action.description)
    }
}

final class PlanUITests:OpenMOBIScenario {
    private func row(_ id:String) -> XCUIElement {
        app.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    private func choose(_ id:String,_ value:String,up:Bool = true) {
        let field = row(id)
        locate(field,up:up)
        field.tap()
        let item = app.buttons[value].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:6),value)
        item.tap()
    }
    private func card(_ name:String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'plan-' AND label CONTAINS %@",name)).firstMatch
    }

    // Match the Android range test. Merely finding a scrolled or clipped
    // inline label does not prove the explanation is visible after Save.
    private func rejectInvertedRange(_ prefix:String, shotName:String) {
        fill(prefix+"-rate-lower","50",empty:true)
        fill(prefix+"-rate-upper","40",empty:true)
        tap("save-"+prefix)
        let footer = row(prefix+"-error")
        let text = "Use non-negative numbers with the lower limit no greater than the upper. Set at least one limit to enable."
        XCTAssertTrue(footer.waitForExistence(timeout:5))
        shot(shotName)
        XCTAssertEqual(footer.label,text)
        XCTAssertTrue(footer.isHittable)
        XCTAssertTrue(app.frame.contains(footer.frame))
        let save = app.buttons["save-"+prefix]
        for suffix in ["lower","upper"] {
            let input = app.textFields[prefix+"-rate-"+suffix].firstMatch
            XCTAssertTrue(input.isHittable)
            XCTAssertGreaterThanOrEqual(input.frame.minY,save.frame.maxY)
            XCTAssertLessThanOrEqual(input.frame.maxY,footer.frame.minY)
            print("RANGE_INPUT",input.identifier,input.frame,footer.frame)
        }
        XCTAssertFalse(row(prefix+"-rate-error").exists)
        XCTAssertTrue(save.isHittable)
        fill(prefix+"-rate-upper","80")
        if prefix == "plan" { tap("plan-keyboard-done") }
        let hidden = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:footer)
        XCTAssertEqual(XCTWaiter.wait(for:[hidden],timeout:5),.completed)
        XCTAssertFalse(row(prefix+"-rate-error").exists)
        shot(prefix+"-range-corrected")
    }

    func testDistanceStageProgressAndGuidance() {
        launch(["-demoFixture"])
        tap("new-plan")
        fill("plan-title","Distance check")
        choose("plan-rate-mode","Custom")
        rejectInvertedRange("plan",shotName:"plan-invalid-range")
        openStage("stage-0")
        choose("stage-end","Distance (meters)")
        fill("stage-target","200")
        tap("save-stage")
        let guidance = row("plan-control-help")
        locate(guidance)
        XCTAssertTrue(guidance.label.contains("does not start a treadmill motor"),guidance.label)
        shot("editor-control-help")
        tap("save-plan")
        let saved = card("Distance check")
        locate(saved)
        let planID = saved.identifier
        saved.tap()
        tap("start-plan")
        let progress = row("stage-progress-percent")
        XCTAssertTrue(progress.waitForExistence(timeout:10))
        func percent() -> Int? {
            // LabeledContent can expose either its value or the whole row
            // ("Stage progress, 12%") as the static text's accessibility label.
            guard let value = progress.label.split(whereSeparator: { $0.isWhitespace }).last,
                  value.hasSuffix("%"), let amount = Int(value.dropLast()),
                  (0...100).contains(amount) else { return nil }
            return amount
        }
        let initial = percent() ?? -1
        XCTAssertGreaterThanOrEqual(initial,0,progress.label)
        let advanced = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
            (percent() ?? -1) > initial
        },object:progress)
        XCTAssertEqual(XCTWaiter.wait(for:[advanced],timeout:12),.completed)
        XCTAssertTrue(row("stage-remaining").exists)
        shot("distance-progress")
        tap("pause")
        let held = percent()
        XCTAssertNotNil(held,progress.label)
        Thread.sleep(forTimeInterval:2)
        XCTAssertEqual(percent(),held,progress.label)
        shot("distance-paused")
        tap("finish")
        tap("save")
        tap("close-report")
        app.terminate()
        app.launch()
        tap("source-1")
        let reopened = app.buttons[planID].firstMatch
        locate(reopened)
        reopened.tap()
        let rates = app.staticTexts.matching(NSPredicate(format:"label CONTAINS '50–80 rpm'")).firstMatch
        locate(rates)
        shot("plan-range-reopened")
    }

    func testPlanWaitsForEquipmentCounters() {
        let cancel = app.buttons["cancel-plan-start"].firstMatch
        let clock = app.staticTexts["elapsed"].firstMatch
        func open(_ fixture: String) {
            launch(["-demoFixture","-shortProgram",fixture])
            tap("source-1")
            tap("plan-training-test")
            tap("start-plan")
            XCTAssertTrue(cancel.waitForExistence(timeout:4))
            XCTAssertFalse(clock.exists)
        }
        open("-missingCounters")
        shot("sensor-wait")
        cancel.tap()
        let start = app.buttons["start-plan"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout:4))
        XCTAssertFalse(clock.exists)
        shot("sensor-cancelled")
        let stamp = ProcessInfo.processInfo.systemUptime
        start.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout:4))
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout:12))
        let delay = ProcessInfo.processInfo.systemUptime - stamp
        print("COUNTER_TIMEOUT",delay)
        XCTAssertGreaterThanOrEqual(delay,8)
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format:"label CONTAINS 'distance or stroke data'")).firstMatch.exists)
        shot("sensor-timeout")
        alert.buttons.firstMatch.tap()
        XCTAssertTrue(start.waitForExistence(timeout:4))
        app.terminate()
        app.launch()
        tap("History")
        locate(row("history-empty"))
        XCTAssertFalse(clock.exists)
        shot("sensor-no-record")
        app.terminate()

        open("-delayedCounters")
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        XCTAssertFalse(cancel.exists)
        let initial = clock.label
        let advanced = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
            clock.label != initial
        },object:clock)
        XCTAssertEqual(XCTWaiter.wait(for:[advanced],timeout:5),.completed)
        shot("sensor-started")
        tap("finish")
        tap("save")
        tap("close-report")
        app.terminate()
        app.launch()
        tap("History")
        let records = app.buttons.matching(NSPredicate(format:"identifier MATCHES 'record-[0-9A-F-]{36}'"))
        locate(records.firstMatch)
        XCTAssertEqual(records.count,1)
        shot("sensor-recorded")
    }

    func testOfflineCopyAndDelete() {
        launch(["-homeFixture"])
        tap("plan-warmup_elliptical")
        XCTAssertTrue(app.staticTexts["Device not connected"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(row("delete-plan").exists)
        shot("builtin-unconnected")
        tap("Copy & edit")
        fill("plan-title","Independent")
        openStage("stage-0")
        choose("stage-end","Distance (meters)")
        fill("stage-target","0")
        tap("save-stage")
        XCTAssertTrue(row("stage-error").waitForExistence(timeout:5))
        shot("zero-distance")
        fill("stage-target","500")
        fill("stage-resistance","101")
        tap("save-stage")
        XCTAssertTrue(row("stage-error").waitForExistence(timeout:5))
        shot("invalid-resistance")
        fill("stage-resistance","35")
        tap("save-stage")
        tap("save-plan")
        let copy = card("Independent")
        locate(copy)
        let id = copy.identifier
        copy.tap()
        shot("changed-copy")
        tapListRow("delete-plan",footer:186)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout:5))
        shot("delete-confirmation")
        let cancel = app.alerts.firstMatch.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout:5))
        cancel.tap()
        XCTAssertTrue(row("delete-plan").waitForExistence(timeout:5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        shot("cancel-retained")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["current-user"].firstMatch.waitForExistence(timeout:15))
        tap("source-1")
        let retained = card("Independent")
        locate(retained)
        XCTAssertEqual(retained.identifier,id)
        shot("cancel-reopened")
        retained.tap()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout:8))
        shot("cancel-detail")
        tapListRow("delete-plan",footer:186)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout:5))
        shot("retry-delete")
        tap("confirm-delete-plan")
        locate(row("reset-plans"))
        XCTAssertFalse(app.buttons[id].exists)
        app.terminate()
        app.launch()
        tap("plan-warmup_elliptical")
        shot("builtin-intact")
        XCTAssertFalse(card("Independent").exists)
    }

    func testStrokesAndArchivedRanges() {
        launch(["-homeFixture","-oldPlanFixture"])
        tap("source-1")
        let legacy = app.buttons["legacy-plans"].firstMatch
        locate(legacy)
        XCTAssertEqual(legacy.label,"1 old plan needs an equipment type")
        shot("one-legacy-plan")
        tap("legacy-plans")
        shot("unclassified")
        tap("Old workout")
        tap("Rower")
        let preview = row("preview-archived-hints")
        locate(preview)
        XCTAssertFalse(row("plan-rate-lower").exists)
        preview.tap()
        shot("archive-confirmation")
        tap("Cancel")
        XCTAssertFalse(row("plan-rate-lower").exists)
        preview.tap()
        tap("apply-archived-hints")
        let lower = app.textFields["plan-rate-lower"].firstMatch
        locate(lower,up:false)
        XCTAssertEqual(lower.value as? String,"21")
        XCTAssertEqual(app.textFields["plan-rate-upper"].firstMatch.value as? String,"30")
        shot("archive-imported")
        tapListRow("stage-actions-0",footer:50)
        let remove = app.buttons["Remove stage"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout:4))
        XCTAssertFalse(remove.isEnabled)
        shot("stage-last")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.09,dy:0.18)).tap()
        openStage("stage-0")
        choose("stage-end","Stroke count")
        fill("stage-target","36")
        tap("preview-cadence")
        shot("cadence-import")
        tap("Confirm")
        XCTAssertEqual(app.textFields["stage-rate-lower"].firstMatch.value as? String,"26")
        XCTAssertEqual(app.textFields["stage-rate-upper"].firstMatch.value as? String,"26")
        shot("cadence-values")
        tap("save-stage")
        tap("save-plan")
        app.terminate()
        app.launch()
        choose("plan-equipment","Rower")
        tap("source-1")
        let stored = card("Old workout")
        locate(stored)
        stored.tap()
        shot("old-reopened")
        locate(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '26–26 spm'")).firstMatch)
    }

    func testManualTargetsAndRestDefaults() {
        launch(["-homeFixture","-oldPlanFixture"])
        choose("plan-equipment","Treadmill")
        tap("source-1")
        let item = card("Incline")
        locate(item)
        item.tap()
        tap("Edit")
        openStage("stage-0")
        fill("stage-speed","400")
        tap("save-stage")
        XCTAssertTrue(row("stage-error").waitForExistence(timeout:4))
        shot("invalid-speed")
        fill("stage-speed","8.5")
        fill("stage-incline","101")
        tap("save-stage")
        XCTAssertTrue(row("stage-error").waitForExistence(timeout:4))
        shot("invalid-incline")
        fill("stage-incline","2")
        tap("save-stage")
        openStage("add-step")
        choose("stage-kind","Easy recovery")
        checkOff()
        shot("recovery-off")
        choose("stage-rate-mode","Custom")
        rejectInvertedRange("stage",shotName:"invalid-range")
        tap("save-stage")
        openStage("add-step")
        choose("stage-kind","Wind down")
        checkOff()
        shot("cooldown-off")
        tap("save-stage")
        tap("save-plan")
        locate(item)
        item.tap()
        shot("manual-saved")
        locate(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '8.5 km/h'")).firstMatch)
        locate(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '50–80 spm'")).firstMatch)
    }

    private func checkOff() {
        for id in ["stage-rate-mode","stage-heart-mode"] {
            let mode = app.buttons[id].firstMatch
            locate(mode)
            let value = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == 'Off'"),object:mode)
            XCTAssertEqual(XCTWaiter.wait(for:[value],timeout:4),.completed,id + " " + mode.debugDescription)
        }
    }
}

extension PlanUITests {
    func testStageListAndSessionOnlyMute() {
        launch(["-demoFixture","-shortProgram","-rangeFixture"])
        for run in 1...2 {
            tap("source-1")
            tap("plan-training-test")
            tap("start-plan")
            let clock = app.staticTexts["elapsed"].firstMatch
            XCTAssertTrue(clock.waitForExistence(timeout:9))
            let before = clock.label
            tap("stage-overview")
            let mute = app.buttons["mute-hints"].firstMatch
            XCTAssertTrue(mute.waitForExistence(timeout:7))
            XCTAssertEqual(mute.label,"Mute this use")
            shot("stages-\(run)")
            if run == 1 {
                mute.tap()
                XCTAssertEqual(mute.label,"Unmute")
                shot("stages-muted")
            }
            tap("close-stages")
            Thread.sleep(forTimeInterval:2)
            XCTAssertGreaterThan(clock.label,before)
            if run == 1 {
                locate(mute)
                XCTAssertEqual(mute.label,"Unmute")
                shot("ranges-active")
                tap("pause")
                shot("ranges-paused")
            }
            tap("finish")
            tap("save")
            tap("close-report")
        }
    }
}
