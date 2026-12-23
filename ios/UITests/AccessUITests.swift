import XCTest

final class AccessUITests:OpenMOBIScenario {
    private func measure(_ item:XCUIElement,_ id:String) {
        XCTAssertTrue(item.waitForExistence(timeout:5),id)
        let bounds = item.frame
        print("ACCESS",id,bounds,item.label)
        let previous = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previous }
        // Subtracting two screen coordinates on a 3x display can report
        // 43.99999999999997 for 132 pixels. Allow one ULP of the endpoints.
        let dx = max(bounds.minX.ulp,bounds.maxX.ulp)
        let dy = max(bounds.minY.ulp,bounds.maxY.ulp)
        XCTAssertGreaterThanOrEqual(bounds.width + dx,44,id)
        XCTAssertGreaterThanOrEqual(bounds.height + dy,44,id)
        XCTAssertFalse(item.label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,id)
        XCTAssertNotEqual(item.label,id)
    }
    private func button(_ id:String) { measure(app.buttons[id].firstMatch,id) }
    func testLargeCounters() {
        continueAfterFailure = false
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages","(en)","-AppleLocale","en_US","-totalsFixture"]
        app.launch()
        let time = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(time.waitForExistence(timeout:12))
        XCTAssertEqual(time.label,"99:59:59")
        shot("long-paused")
        for (id,number) in [("distance","10000.00"),("calories","99999.0")] {
            let item = app.descendants(matching:.any)["metric-"+id].firstMatch
            locate(item)
            XCTAssertTrue((item.value as? String ?? "").contains(number),item.description)
        }
        shot("long-metrics")
        // The open workout must not contribute to saved totals.
        app.navigationBars.buttons.element(boundBy:0).tap()
        XCTAssertTrue(app.buttons["return-workout"].firstMatch.waitForExistence(timeout:10))
        XCTAssertTrue(app.switches["demo"].firstMatch.waitForExistence(timeout:6))
        tap("History")
        let caption = app.staticTexts["history-caption"].firstMatch
        locate(caption)
        XCTAssertTrue(caption.label.contains("11 demo"),caption.label)
        let energy = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '10100770'")).firstMatch
        XCTAssertTrue(energy.waitForExistence(timeout:6))
        shot("long-history-paused")
        tap("return-workout")
        XCTAssertTrue(time.waitForExistence(timeout:6))
        XCTAssertEqual(time.label,"99:59:59")
        tap("finish")
        tap("save")
        tap("close-report")
        XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
        // The homepage is available again after saving. The clock and
        // distance above must contribute exactly once to these totals.
        let today = app.buttons["today"].firstMatch
        if !today.exists {
            let expand = app.buttons["expand-today"].firstMatch
            let collapse = app.buttons["collapse-today"].firstMatch
            button("expand-today")
            shot("long-collapsed")
            // The whole row must respond, including the gap between label and chevron.
            expand.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
            XCTAssertTrue(today.waitForExistence(timeout:5))
            locate(collapse)
            button("collapse-today")
            collapse.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
            XCTAssertTrue(expand.waitForExistence(timeout:5))
            expand.tap()
            XCTAssertTrue(today.waitForExistence(timeout:5))
        }
        locate(today)
        shot("long-home")
        let value = today.label.replacingOccurrences(of:",",with:"")
        print("TODAY",value)
        for key in ["1018079","10200769","13","1020011.2","12 demo"] {
            XCTAssertTrue(value.contains(key),value)
        }
        let start = today.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.7))
        let end = today.coordinate(withNormalizedOffset:CGVector(dx:0.06,dy:0.7))
        start.press(forDuration:0.1,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.2)
        // Horizontal scrolling must not open history.
        XCTAssertTrue(today.isHittable)
        XCTAssertFalse(app.buttons["history-search"].firstMatch.exists)
        XCTAssertFalse(app.buttons["return-workout"].firstMatch.exists)
        shot("long-scrolled")
        tap("today")
        // The history list can retain its earlier scroll offset. Check the
        // selected day before scrolling back to the actions at the top.
        XCTAssertTrue(caption.waitForExistence(timeout:10))
        locate(caption)
        XCTAssertTrue(caption.label.contains("12 demo"),caption.label)
        let title = app.staticTexts["history-list-title"].firstMatch
        locate(title)
        XCTAssertEqual(title.label,"All records · 13")
        let savedEnergy = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '10200769'")).firstMatch
        XCTAssertTrue(savedEnergy.waitForExistence(timeout:6))
        shot("long-history-results")
        let search = app.buttons["history-search"].firstMatch
        locate(search,up:false)
        XCTAssertTrue(search.isHittable)
        shot("long-history")
    }

    func testSliderAndLateMeasurement() {
        launch(["-demoFixture","-mbepFixture","-pipTrace"])
        tap("start")
        let timer = app.staticTexts["elapsed"].firstMatch
        let preview = app.sliders["level-slider"].firstMatch
        let reported = app.staticTexts["reported-level"].firstMatch
        let feedback = app.staticTexts["feedback"].firstMatch
        func expectWrites(_ count:Int) {
            let trace = timer.value as? String ?? ""
            print("SLIDER_TRACE",trace,preview.value as Any)
            XCTAssertTrue(trace.split(separator:" ").contains(Substring("writes=\(count)")))
        }
        func wait(_ text:String,timeout:Double = 13) {
            let condition = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@",text),object:feedback)
            XCTAssertEqual(XCTWaiter.wait(for:[condition],timeout:timeout),.completed,text)
        }
        tap("level-help")
        let explanation = app.alerts.firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout:5))
        shot("level-explanation")
        explanation.buttons["Close"].firstMatch.tap()
        XCTAssertFalse(explanation.exists)
        locate(preview)
        XCTAssertTrue(reported.label.contains("6 · 25%"),reported.label)
        expectWrites(0)
        shot("slider-before")
        preview.adjust(toNormalizedSliderPosition:1)
        wait("Target 24",timeout:4)
        XCTAssertFalse(app.buttons["more"].firstMatch.isEnabled)
        XCTAssertTrue(reported.label.contains("6 · 25%"))
        expectWrites(1)
        shot("slider-request")
        wait("Unconfirmed")
        shot("slider-unconfirmed")
        wait("Reading matches")
        XCTAssertTrue(reported.label.contains("24 · 100%"))
        expectWrites(1)
        shot("slider-matched")
        locate(preview)
        preview.adjust(toNormalizedSliderPosition:0)
        wait("Target 1 ·",timeout:4)
        XCTAssertFalse(app.buttons["less"].firstMatch.isEnabled)
        expectWrites(2)
        tap("more")
        wait("Target 2 ·",timeout:4)
        expectWrites(3)
        shot("slider-overwritten")
        wait("Reading matches")
        XCTAssertTrue(reported.label.contains("2 · 8%"),reported.label)
        tap("less")
        wait("Reading matches")
        XCTAssertTrue(reported.label.contains("1 · 4%"),reported.label)
        expectWrites(4)
        shot("slider-min")
        tap("finish")
        tap("save")
        tap("close-report")
        XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
    }

    func testPrimaryActionsAndSpokenUnits() {
        launch(["-languageFixture"])
        ["current-user","connect","new-plan","plan-equipment","plan-duration"].forEach(button)
        shot("touch-cold")
        tap("Devices")
        button("scan")
        XCTAssertEqual(app.buttons.matching(identifier:"scan").count,1)
        shot("touch-devices")
        app.terminate()
        launch(["-demoFixture"])
        ["start","control-only","connection"].forEach(button)
        tap("start")
        let time = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(time.waitForExistence(timeout:10))
        let rate = app.descendants(matching:.any)["metric-cadence"].firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout:6))
        XCTAssertTrue((rate.value as? String)?.contains("revolutions per minute") == true,rate.description)
        let heart = app.descendants(matching:.any)["metric-heart_rate"].firstMatch
        XCTAssertTrue((heart.value as? String)?.contains("beats per minute") == true,heart.description)
        button("pause")
        button("finish")
        let increase = app.buttons["more"].firstMatch
        locate(increase)
        ["more","less"].forEach(button)
        shot("touch-training")
        tap("leave-workout")
        tap("History")
        button("return-workout")
        tap("return-workout")
        tap("pause")
        button("pause")
        let stopped = time.label
        tap("finish")
        XCTAssertTrue(app.buttons["save"].firstMatch.waitForExistence(timeout:6))
        XCTAssertEqual(time.label,stopped)
        shot("touch-finish")
        tap("save")
        tap("close-report")
        XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
    }
}
