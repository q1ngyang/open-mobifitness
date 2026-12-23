import XCTest

extension OpenMOBIScenario {
    // A partially visible control behind iOS's floating tab bar can still
    // report isHittable. Make room for the entire plot before swiping its row.
    func revealSeries(_ first:XCUIElement) {
        locate(first)
        let screen = app.frame
        if screen.width < 810 {
            for _ in 0..<4 {
                let y = first.frame.midY - screen.minY
                if y > 145 && y < screen.height-375 { break }
                let delta = min(195,max(-130,y-235))
                let from = app.coordinate(withNormalizedOffset:CGVector(dx:0.52,dy:0.57))
                from.press(forDuration:0.1,thenDragTo:from.withOffset(CGVector(dx:0,dy:-delta)),
                           withVelocity:.slow,thenHoldForDuration:0.3)
            }
            XCTAssertGreaterThan(first.frame.minY,screen.minY+90)
            XCTAssertLessThan(first.frame.maxY,screen.maxY-300)
        }
        XCTAssertGreaterThanOrEqual(first.frame.height,44)
        XCTAssertTrue(first.isSelected)
    }

    func previewExport(_ expected:String) {
        tap("history-more",up:false)
        let export = app.buttons.matching(NSPredicate(
            format:"identifier == 'history-export-report' OR label == 'Export statistics CSV'")).firstMatch
        XCTAssertTrue(export.waitForExistence(timeout:5))
        export.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout:5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",expected)).firstMatch.exists)
    }
}

final class StatisticsUITests:OpenMOBIScenario {
    private var clock:XCUIElement { app.staticTexts["elapsed"].firstMatch }
    private func field(_ key:String) -> String {
        let raw = clock.value as? String ?? ""
        return raw.split(separator:" ").first { $0.hasPrefix(key+"=") }.map { String($0.dropFirst(key.count+1)) } ?? ""
    }
    private func save(_ tag:String) {
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout:15))
        let local = app.descendants(matching:.any).matching(
            NSPredicate(format:"label == 'On My iPhone' OR label == 'On My iPad'")).firstMatch
        XCTAssertTrue(local.exists)
        // On iOS 27 the copy picker has no editable filename. Bound the
        // actual write for the local Files verification after shutdown.
        print("STATS_LOCAL",tag,"start",Date().timeIntervalSince1970)
        shot("save-"+tag)
        save.tap()
        let complete = app.alerts.firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout:15))
        XCTAssertTrue(complete.staticTexts["Transfer complete"].exists)
        print("STATS_LOCAL",tag,"end",Date().timeIntervalSince1970)
        shot("complete-"+tag)
        complete.buttons["Close"].firstMatch.tap()
    }
    func testFilteredAndSingleReportsDuringTraining() {
        launch(["-ownerFixture","-demoFixture","-pipTrace"])
        tap("start")
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        let id = field("id")
        XCTAssertNotNil(UUID(uuidString:id))
        let point = field("point")
        tap("leave-workout")
        tap("History")
        tap("history-owner")
        tap("All users")
        let records = app.buttons.matching(NSPredicate(format:"identifier MATCHES 'record-[0-9A-F-]{36}'"))
        locate(records.firstMatch)
        shot("statistics-filtered")
        previewExport("2 records · all pages")
        shot("statistics-preview")
        app.alerts.buttons["Cancel"].firstMatch.tap()
        previewExport("2 records · all pages")
        app.alerts.buttons["Confirm"].firstMatch.tap()
        let saveButton = app.buttons["Save"].firstMatch
        XCTAssertTrue(saveButton.waitForExistence(timeout:15))
        app.buttons["Cancel"].firstMatch.tap()
        let cancelled = app.alerts.firstMatch
        XCTAssertTrue(cancelled.waitForExistence(timeout:10))
        XCTAssertTrue(cancelled.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Cancelled'")).firstMatch.exists)
        shot("statistics-cancelled")
        cancelled.buttons["Close"].firstMatch.tap()
        previewExport("2 records · all pages")
        app.alerts.buttons["Confirm"].firstMatch.tap()
        save("filtered")
        locate(records.firstMatch)
        records.firstMatch.tap()
        tap("record-more")
        XCTAssertTrue(app.buttons["record-menu-statistics"].firstMatch.waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["record-menu-samples"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["record-delete"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["record-correct"].firstMatch.isEnabled)
        shot("statistics-actions-locked")
        tap("record-menu-statistics")
        save("single")
        tap("return-workout")
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        XCTAssertEqual(field("id"),id)
        XCTAssertNotEqual(field("point"),point)
        XCTAssertEqual(field("writes"),"0")
        tap("more")
        Thread.sleep(forTimeInterval:2)
        XCTAssertEqual(field("writes"),"1")
        shot("statistics-return")
        tap("finish")
        tap("save")
        tap("close-report")
    }
}

/// Matches the fixed record IDs in V032ReportTest. The test starts on Train
/// and uses the same imported Room data for both unit systems.
final class ReportUITests:OpenMOBIScenario {
    func testMetricAndImperialReports() {
        for dark in [false,true] {
            launch(["-reportFixture"]+(dark ? ["-imperialReport"] : []))
            tap("History")
            let prefix = dark ? "imperial-" : "metric-"
            for (machine,id,metric,expected) in [
                ("dumbbell","229eb416-bd78-370c-964b-1ba793c6e8d2","LOAD",dark ? "27.6" : "12.5"),
                ("jump","062a1bcb-aea1-3e03-8249-fee78295c827","CADENCE","56"),
                ("treadmill","25306c92-132e-3fa7-99aa-3865ae04d2c7","STRIDE",dark ? "2.82" : "0.86"),
                ("rower","7392f431-3cca-33f7-9450-2ca17f7761a3","PACE","03:07"),
                ("bike","cc1d5b07-9750-31ce-95c2-1bb0b7d44aaf","RESISTANCE","7.6 · 24%"),
                ("elliptical","b40f1365-8d40-3feb-941a-95b2ef167068","RESISTANCE","7.6 · 32%")
            ] {
                tapListRow("record-"+id.uppercased())
                let heading = app.descendants(matching:.any)["record-current-owner"].firstMatch
                XCTAssertTrue(heading.waitForExistence(timeout:10))
                XCTAssertTrue(app.buttons["correct-owner-inline"].firstMatch.isHittable)
                XCTAssertTrue(app.staticTexts["Plan not recorded"].firstMatch.exists)
                let distance = app.descendants(matching:.any)["report-distance"].firstMatch
                if ["dumbbell","jump"].contains(machine) {
                    XCTAssertFalse(distance.exists)
                } else { XCTAssertTrue(distance.waitForExistence(timeout:5)) }
                shot(prefix+machine+"-detail")
                func check(_ key:String,_ value:String) {
                    let mean = app.descendants(matching:.any).matching(identifier:"report-mean-"+key).firstMatch
                    locate(mean)
                    // A midpoint touching the edge of a floating tab bar can
                    // be hittable even when it covers part of the reading.
                    let screen = app.frame
                    if mean.frame.maxY > screen.maxY-110 {
                        let from = app.coordinate(withNormalizedOffset:CGVector(dx:0.44,dy:0.62))
                        let to = app.coordinate(withNormalizedOffset:CGVector(dx:0.44,dy:0.43))
                        from.press(forDuration:0.1,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.25)
                    }
                    XCTAssertGreaterThan(mean.frame.minY,screen.minY+90)
                    XCTAssertLessThan(mean.frame.maxY,screen.maxY-88)
                    XCTAssertTrue((mean.label+" "+(mean.value as? String ?? "")).contains(value),mean.description)
                }
                check(metric,expected)
                // Rower pace has a long unit. Check the actual edges as well
                // as the number, since a clipped column is still accessible.
                let screen = app.frame
                if (390...460).contains(screen.width) {
                    let table = app.descendants(matching:.any)["report-table"].firstMatch
                    XCTAssertTrue(table.exists,machine)
                    let left = app.staticTexts["report-key-"+metric].firstMatch
                    let right = app.descendants(matching:.any)["report-low-"+metric].firstMatch
                    XCTAssertTrue(left.exists && right.exists,machine)
                    XCTAssertGreaterThanOrEqual(left.frame.minX,screen.minX+24,machine)
                    XCTAssertLessThanOrEqual(right.frame.maxX,screen.maxX-24,machine)
                }
                shot(prefix+machine+"-measure")
                if machine == "rower" { check("RESISTANCE","7.6 · 48%") }
                let start = app.buttons["report-series-"+(["jump","dumbbell"].contains(machine) ? "HEART" : "POWER")].firstMatch
                revealSeries(start)
                if ["rower","bike","elliptical"].contains(machine) {
                    let level = app.buttons["report-series-RESISTANCE"].firstMatch
                    let y = (start.frame.midY-app.frame.minY)/app.frame.height
                    for _ in 0..<4 {
                        if level.exists && level.isHittable && level.frame.maxX <= app.frame.maxX-20 { break }
                        let from = app.coordinate(withNormalizedOffset:CGVector(dx:0.76,dy:y))
                        let to = app.coordinate(withNormalizedOffset:CGVector(dx:0.25,dy:y))
                        from.press(forDuration:0.1,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.2)
                    }
                    XCTAssertTrue(level.isHittable)
                    level.tap()
                    XCTAssertTrue(level.isSelected)
                }
                let readout = app.descendants(matching:.any)["detail-chart-readout"].firstMatch
                XCTAssertTrue(readout.waitForExistence(timeout:4))
                XCTAssertLessThan(readout.frame.maxY+210,app.frame.maxY-84)
                shot(prefix+machine+"-chart")
                let close = app.buttons["close-detail"].firstMatch
                if close.exists { close.tap() }
                else { app.navigationBars.buttons.element(boundBy:0).tap() }
            }
            app.terminate()
        }
    }
}
