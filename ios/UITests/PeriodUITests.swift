import XCTest

final class PeriodUITests:OpenMOBIScenario {
    private var old:Int { Calendar(identifier:.gregorian).component(.year,from:Date())-2 }
    private func element(_ id:String) -> XCUIElement {
        app.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    private func choose(_ id:String,_ value:String) {
        let control = element(id)
        locate(control,up:false)
        control.tap()
        let option = app.buttons.matching(NSPredicate(format:"label == %@",value)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout:6),value)
        option.tap()
    }
    private func count(_ n:Int,all:Bool = false) {
        let title = element("history-list-title")
        locate(title)
        let text = (all ? "All records" : "Last six months")+" · "+String(n)
        XCTAssertEqual(title.label,text)
    }

    private func selectPeriod(_ key:String,_ name:String) {
        let button = app.buttons["history-period-"+key].firstMatch
        locate(button,up:false)
        XCTAssertEqual(button.label,name)
        XCTAssertGreaterThanOrEqual(button.frame.height,44)
        XCTAssertGreaterThanOrEqual(button.frame.width,44)
        button.tap()
        XCTAssertTrue(button.isSelected)
    }

    func testTrendsAndSelection() {
        launch(["-browserFixture"])
        tap("History")
        let next = app.buttons["history-next"].firstMatch
        let previous = app.buttons["history-previous"].firstMatch
        let today = app.buttons["history-today"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout:6))
        let week = today.label
        XCTAssertTrue(week.contains(" – "))
        XCTAssertFalse(next.isEnabled)
        let bars = element("history-bars")
        locate(bars)
        shot("01-trends")
        let calendar = Calendar(identifier:.gregorian)
        let now = Date()
        let weekday = calendar.component(.weekday,from:now)
        let position = CGFloat((weekday+5)%7)
        bars.coordinate(withNormalizedOffset:CGVector(dx:((position+0.5)/7)*0.89,dy:0.65)).tap()
        let caption = element("history-caption")
        let selectedDay = String(calendar.component(.day,from:now)) + " · 40.0 min"
        XCTAssertTrue(caption.label.hasPrefix(selectedDay),caption.label)
        shot("02-selected-day")
        tap("history-previous",up:false)
        XCTAssertNotEqual(today.label,week)
        XCTAssertTrue(caption.exists)
        XCTAssertFalse(caption.label.contains("40.0 min"),caption.label)
        XCTAssertTrue(next.isEnabled)
        shot("03-previous")
        tap("history-next")
        XCTAssertEqual(today.label,week)
        selectPeriod("month","Month")
        XCTAssertTrue(today.label.contains(" / "))
        shot("04-month")
        // A day between the first two interior tick labels must remain
        // selectable in a month with either 28, 29, 30 or 31 days.
        bars.coordinate(withNormalizedOffset:CGVector(dx:0.31,dy:0.55)).tap()
        let selected = caption.label.components(separatedBy:" · ").first.flatMap(Int.init)
        XCTAssertTrue((9...13).contains(selected ?? 0),caption.label)
        shot("04-selected-between-labels")
        selectPeriod("year","Year")
        let current = String(old+2)
        XCTAssertEqual(today.label,current)
        tap("history-previous")
        tap("history-previous")
        XCTAssertEqual(today.label,String(old))
        shot("05-year")
        selectPeriod("all_items","All")
        XCTAssertEqual(today.label,"All")
        XCTAssertFalse(previous.isEnabled)
        XCTAssertFalse(next.isEnabled)
        shot("06-all")
        tap("history-today")
        selectPeriod("year","Year")
        XCTAssertEqual(today.label,current)
        shot("07-current-year")
        selectPeriod("week","Week")
        XCTAssertEqual(today.label,week)
        count(1)
    }

    func testBrowseArchivedJanuaryAndReturn() {
        launch(["-browserFixture"])
        tap("History")
        tap("history-search")
        fill("history-query","Browser fixture",empty:true)
        app.textFields["history-query"].firstMatch.typeText("\n")
        shot("10-browser")
        count(1)
        tap("history-archive")
        count(1,all:true)
        choose("history-year",String(old))
        count(2,all:true)
        choose("history-month","Jan")
        count(1,all:true)
        let january = app.buttons["record-3AC41FCC-E04D-338E-9546-07E8CC5B6490"].firstMatch
        locate(january)
        XCTAssertTrue(january.label.contains("40:00"))
        XCTAssertFalse(element("history-bars").exists)
        shot("11-archived")
        tap("Train")
        tap("History")
        count(1,all:true)
        locate(january)
        shot("12-same-january")
        choose("history-year","All years")
        count(3,all:true)
        shot("13-all-years")
        choose("history-month","Jan")
        let year = element("history-year")
        XCTAssertTrue((year.label+" "+(year.value as? String ?? "")).contains(String(old+2)))
        choose("history-year",String(old))
        count(1,all:true)
        locate(january)
        tap("history-back",up:false)
        count(1)
        tap("history-clear",up:false)
        app.textFields["history-query"].firstMatch.typeText("____\n")
        let empty = app.staticTexts["history-empty"].firstMatch
        locate(empty)
        XCTAssertTrue(empty.label.contains("No matches"))
        shot("14-empty-search")
        tap("history-reset")
        count(1)
        XCTAssertFalse(app.textFields["history-query"].firstMatch.exists)
    }

    func testOwnerSourceAndEquipment() {
        launch(["-ownerFixture"])
        tap("History")
        choose("history-owner","All users")
        count(2)
        choose("history-owner","Historical · unassigned")
        count(1)
        shot("20-historical")
        choose("history-filters","Equipment")
        count(0)
        shot("21-real-only")
        choose("history-filters","Demo")
        count(1)
        choose("history-equipment","Elliptical")
        count(0)
        shot("22-no-elliptical")
        choose("history-equipment","Bike")
        count(1)
        let record = app.buttons.matching(NSPredicate(format:"identifier MATCHES 'record-[0-9A-F-]{36}'")).firstMatch
        locate(record)
        XCTAssertTrue(record.label.contains("QA Legacy"))
        shot("23-legacy")
    }
}
