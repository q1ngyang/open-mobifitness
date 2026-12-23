import XCTest

// Exercise the same controls available in an ordinary installation. Each test
// gets its own database. Only storage tests inject open or save failures.
final class FlowUITests:OpenMOBIScenario {
    private var clock:XCUIElement { app.staticTexts["elapsed"].firstMatch }
    private var records:XCUIElementQuery {
        app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'record-'"))
    }
    private func field(_ key:String) -> String {
        let raw = clock.value as? String ?? ""
        return raw.split(separator:" ").first { $0.hasPrefix(key+"=") }.map { String($0.dropFirst(key.count+1)) } ?? ""
    }
    private func waitForClock() {
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        XCTAssertNotNil(UUID(uuidString:field("id")))
    }
    private func menu(_ id:String,_ title:String) {
        let anchor = app.descendants(matching:.any)[id].firstMatch
        locate(anchor)
        anchor.tap()
        let option = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",title)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout:6),title)
        // The menu appears in the accessibility tree before its opening
        // transition has assigned the options valid activation points.
        for _ in 0..<30 {
            let frame = option.frame
            if !frame.isEmpty && app.frame.contains(frame) { break }
            Thread.sleep(forTimeInterval:0.1)
        }
        XCTAssertFalse(option.frame.isEmpty,title)
        Thread.sleep(forTimeInterval:0.45)
        XCTAssertTrue(option.isHittable,title)
        print("MENU_CHOICE",id,title,option.frame)
        option.tap()
    }
    func testStorageRetryRestoresPausedWorkout() {
        launch(["-demoFixture","-pipTrace"])
        tap("start")
        waitForClock()
        Thread.sleep(forTimeInterval:3)
        tap("pause")
        let id = field("id"), point = field("point"), stopped = clock.label
        XCTAssertGreaterThan(Int(point) ?? 0,0)
        XCTAssertEqual(field("running"),"false")
        XCTAssertEqual(field("writes"),"0")
        shot("retry-before-restart")
        app.terminate()

        // Relaunch the same store without seeding any new data.
        app.launchArguments.removeAll { $0 == "-demoFixture" }
        app.launchArguments.append("-failFirstStoreOpen")
        app.launch()
        let retry = app.buttons["retry-store"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout:12))
        XCTAssertTrue(retry.isHittable)
        XCTAssertTrue(retry.isEnabled)
        XCTAssertTrue(retry.label.contains("Try again"))
        XCTAssertFalse(app.buttons["start"].exists)
        XCTAssertFalse(app.buttons["current-user"].exists)
        XCTAssertFalse(clock.exists)
        shot("retry-unavailable")
        retry.tap()
        waitForClock()
        XCTAssertFalse(retry.exists)
        XCTAssertEqual(field("id"),id)
        XCTAssertEqual(clock.label,stopped)
        XCTAssertEqual(field("point"),point)
        XCTAssertEqual(field("running"),"false")
        XCTAssertEqual(field("writes"),"0")
        shot("retry-restored")
        tap("finish")
        tap("save")
        tap("close-report")
        app.terminate()
        app.launchArguments.removeAll { $0 == "-failFirstStoreOpen" }
        app.launch()
        tap("History")
        locate(records.firstMatch)
        XCTAssertEqual(records.count,1)
        XCTAssertEqual(records.firstMatch.identifier,"record-"+id)
        XCTAssertTrue(user.contains("QA"))
        shot("retry-saved-once")
    }

    // Start at the actual left edge. A swipe in the middle of the
    // dashboard can page the metrics without leaving the workout.
    private func edgeBack(from element:XCUIElement,to destination:XCUIElement,_ name:String) {
        XCTAssertTrue(element.waitForExistence(timeout:7),name)
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset:CGVector(dx:0.003,dy:0.48))
        let end = window.coordinate(withNormalizedOffset:CGVector(dx:0.86,dy:0.48))
        print("EDGE_BACK",name,start.screenPoint,end.screenPoint)
        start.press(forDuration:0.055,thenDragTo:end,withVelocity:550,thenHoldForDuration:0.13)
        XCTAssertTrue(element.waitForNonExistence(timeout:7),name)
        XCTAssertTrue(destination.waitForExistence(timeout:7),name)
        XCTAssertTrue(destination.isHittable,name)
        shot("edge-"+name)
    }

    private func checkDisplayTarget(_ button:XCUIElement) {
        // A native toolbar item's accessibility frame can describe the visible
        // capsule. Probe the 44 pt target with screen taps, without letting
        // XCUIElement.tap() choose a different activation point.
        let bounds = button.frame, window = app.frame
        guard let pixels = app.screenshot().image.cgImage else {
            return XCTFail("Cannot measure the window scale")
        }
        let scale = (CGFloat(pixels.width) / window.width).rounded()
        XCTAssertGreaterThanOrEqual(scale,1)
        XCTAssertEqual(CGFloat(pixels.width),window.width * scale,accuracy:1)
        let target = CGRect(x:((bounds.midX - 22) * scale).rounded() / scale,
                            y:((bounds.midY - 22) * scale).rounded() / scale,
                            width:44,height:44)
        XCTAssertTrue(window.contains(target))
        XCTAssertFalse(button.label.isEmpty)
        let cancel = app.buttons["cancel-metrics"].firstMatch
        let origin = app.coordinate(withNormalizedOffset:.zero)
        // The upper bounds are exclusive. XCTest rounds the requested point
        // to a pixel, so maxY - 0.1 on a 3x screen lands outside the button.
        let pixel = 1 / scale
        for y in [target.minY,target.maxY - pixel] {
            for x in [target.minX,target.midX,target.maxX - pixel] {
                XCTAssertTrue(button.isHittable)
                XCTAssertFalse(cancel.exists)
                let point = origin.withOffset(CGVector(dx:x - window.minX,dy:y - window.minY))
                print("DISPLAY_TOUCH",bounds,target,scale,point.screenPoint)
                point.tap()
                XCTAssertTrue(cancel.waitForExistence(timeout:5),"Display target at \(x), \(y)")
                if x == target.midX { shot(y == target.minY ? "display-top" : "display-bottom") }
                cancel.tap()
                XCTAssertTrue(cancel.waitForNonExistence(timeout:5))
                XCTAssertTrue(app.buttons["exit-control"].firstMatch.waitForExistence(timeout:5))
                XCTAssertFalse(clock.exists)
            }
        }
    }

    func testWorkoutBackDestinationsAndReturn() {
        launch(["-demoFixture","-pipTrace"])
        let banner = app.buttons["return-workout"].firstMatch
        let filters = app.buttons["history-filters"].firstMatch
        let demo = app.switches["demo"].firstMatch
        var ids = Set<String>()
        for staged in [false,true] {
            let kind = staged ? "stage" : "free"
            if staged {
                tap("plan-warmup_elliptical")
                tap("start-plan")
            } else { tap("start") }
            waitForClock()
            Thread.sleep(forTimeInterval:2)
            let id = field("id"), point = Int(field("point")) ?? -1
            XCTAssertTrue(ids.insert(id).inserted)
            XCTAssertGreaterThan(point,0)
            XCTAssertEqual(field("running"),"true")
            XCTAssertEqual(field("writes"),"0")
            shot("edge-"+kind+"-before")
            edgeBack(from:clock,to:banner,kind)
            let page = staged ? filters : demo
            XCTAssertTrue(page.waitForExistence(timeout:6))
            XCTAssertEqual(banner.label.filter { !$0.isWhitespace }.contains("1/4"),staged)
            tap("Settings")
            XCTAssertEqual(app.buttons.matching(identifier:"return-workout").count,1)
            shot("edge-"+kind+"-settings")
            tap(staged ? "Devices" : "History")
            tap("return-workout")
            waitForClock()
            XCTAssertEqual(field("id"),id)
            XCTAssertGreaterThan(Int(field("point")) ?? -1,point)
            XCTAssertEqual(field("writes"),"0")
            XCTAssertEqual(app.buttons.matching(identifier:"finish").count,1)
            tap("pause")
            let frozen = clock.label, last = field("point")
            XCTAssertEqual(field("running"),"false")
            let back = app.buttons["leave-workout"].firstMatch
            XCTAssertTrue(back.label.contains(staged ? "History" : "Devices"))
            back.tap()
            XCTAssertTrue(banner.waitForExistence(timeout:7))
            XCTAssertTrue(page.waitForExistence(timeout:6))
            XCTAssertTrue(banner.label.contains("Paused"))
            shot("edge-"+kind+"-paused")
            let train = app.tabBars.buttons["Train"].firstMatch
            XCTAssertTrue(train.waitForExistence(timeout:6))
            train.tap()
            waitForClock()
            XCTAssertEqual(field("running"),"false")
            XCTAssertEqual(field("id"),id)
            XCTAssertEqual(field("point"),last)
            XCTAssertEqual(clock.label,frozen)
            XCTAssertEqual(field("writes"),"0")
            shot("edge-"+kind+"-restored")
            tap("finish")
            tap("save")
            tap("close-report")
            XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:8))
        }
        tap("control-only")
        let exit = app.buttons["exit-control"].firstMatch
        edgeBack(from:exit,to:banner,"control")
        XCTAssertTrue(demo.waitForExistence(timeout:6))
        XCTAssertTrue(banner.label.contains("Control only"))
        XCTAssertTrue(banner.label.contains("Open training screen"))
        tap("Settings")
        tap("Train")
        XCTAssertTrue(exit.waitForExistence(timeout:6))
        XCTAssertFalse(clock.exists)
        shot("edge-control-restored")
        let start = app.buttons["start"].firstMatch
        let more = app.buttons["more"].firstMatch
        let slider = app.sliders["level-slider"].firstMatch
        let edit = app.buttons["edit-presets"].firstMatch
        XCTAssertTrue(start.isHittable && exit.isHittable)
        XCTAssertEqual(start.frame.midY,exit.frame.midY,accuracy:1)
        let top = min(start.frame.minY,exit.frame.minY)
        // Scrolling to a partly hidden control would mask a layout regression.
        let metrics = app.buttons["edit-metrics"].firstMatch
        for item in [app.buttons["less"].firstMatch,more,slider,edit,metrics,start,exit] {
            XCTAssertTrue(item.exists)
            XCTAssertFalse(item.frame.isEmpty)
            if item.identifier != "start" && item.identifier != "exit-control" {
                XCTAssertLessThanOrEqual(item.frame.maxY,top,item.identifier)
            }
            if item.elementType == .button {
                XCTAssertGreaterThanOrEqual(item.frame.width,43.99,item.identifier)
                if item.identifier == "edit-metrics" {
                    checkDisplayTarget(item)
                } else {
                    XCTAssertGreaterThanOrEqual(item.frame.height,43.99,item.identifier)
                }
            }
            print("CONTROL_FRAME",item.identifier,item.frame,top)
        }
        XCTAssertTrue(more.isHittable && slider.isHittable && edit.isHittable && metrics.isHittable)
        tap("exit-control")
        tap("History")
        locate(records.firstMatch)
        XCTAssertEqual(records.count,2)
        for id in ids { XCTAssertTrue(app.buttons["record-"+id].exists) }
        XCTAssertFalse(banner.exists)
        shot("edge-two-records")
    }

    func testAdaptiveSettingsAndDevices() {
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = tablet ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(["-emptyScanFixture","-savedFixture"])
        tap("Devices")
        if tablet { _ = app.fullScreenForMeasurement(landscape:true,anchor:"scan") }
        let scan = app.buttons["scan"].firstMatch, heart = app.buttons["add-heart"].firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout:8))
        XCTAssertEqual(app.buttons.matching(identifier:"scan").count,1)
        XCTAssertTrue(heart.waitForExistence(timeout:8))
        shot("adaptive-devices")
        if tablet {
            XCTAssertLessThan(scan.frame.maxX,heart.frame.minX)
            XCTAssertTrue(scan.isHittable && heart.isHittable)
        } else {
            XCTAssertLessThan(scan.frame.minY,heart.frame.minY)
        }
        tap("Settings")
        let personal = app.buttons["setting-display"].firstMatch
        let shared = app.buttons["setting-data"].firstMatch
        XCTAssertTrue(personal.waitForExistence(timeout:6))
        shot("adaptive-settings")
        if tablet {
            XCTAssertTrue(shared.waitForExistence(timeout:6))
            XCTAssertLessThan(personal.frame.maxX,shared.frame.minX)
            XCTAssertTrue(personal.isHittable && shared.isHittable)
        }
        tap("setting-pip")
        XCTAssertTrue(app.buttons["settings-metrics-compact"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(app.switches["settings-rotate"].exists)
        XCTAssertFalse(app.switches["settings-hide-heart"].exists)
        shot("adaptive-modes")
    }

    func testTabStacksAndEdgeBack() {
        launch(["-demoFixture","-pipTrace"])
        let plan = app.buttons["plan-warmup_elliptical"].firstMatch
        let detail = app.buttons["start-plan"].firstMatch
        let settings = app.buttons["setting-pip"].firstMatch
        let mode = app.buttons["settings-metrics-compact"].firstMatch
        tap("plan-warmup_elliptical")
        tap("Settings")
        tap("setting-pip")
        XCTAssertTrue(mode.waitForExistence(timeout:6))
        let original = mode.label
        shot("stack-settings")
        tap("Train")
        XCTAssertTrue(detail.waitForExistence(timeout:6))
        shot("stack-plan")
        tap("Settings")
        XCTAssertTrue(mode.waitForExistence(timeout:6))
        XCTAssertEqual(mode.label,original)
        shot("stack-return")
        edgeBack(from:mode,to:settings,"settings")
        tap("Train")
        edgeBack(from:detail,to:plan,"plan")
        tap("start",up:false)
        waitForClock()
        let session = field("id")
        tap("finish")
        tap("save")
        tap("close-report")
        tap("History")
        let row = records.firstMatch
        locate(row)
        let id = row.identifier
        XCTAssertEqual(id,"record-"+session)
        row.tap()
        let more = app.buttons["record-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout:8))
        shot("stack-details")
        tap("Devices")
        XCTAssertTrue(app.switches["demo"].firstMatch.waitForExistence(timeout:6))
        tap("History")
        XCTAssertTrue(more.waitForExistence(timeout:6))
        shot("stack-history")
        edgeBack(from:more,to:app.buttons[id].firstMatch,"history")
        XCTAssertEqual(records.count,1)
        tap("Devices")
        tap("connection-help")
        tap("open-diagnostics")
        let logging = app.switches["packet-logging"].firstMatch
        XCTAssertTrue(logging.waitForExistence(timeout:7))
        shot("stack-diagnostics")
        let close = app.buttons["close-connection-help"].firstMatch
        edgeBack(from:logging,to:close,"devices")
        tap("close-connection-help")
        XCTAssertTrue(app.buttons["connection-help"].firstMatch.waitForExistence(timeout:6))
    }

    func testSimulatedFoldReviewAndReadOnlyRetry() {
        launch(["-demoFixture","-foldFixture"])
        tap("Devices")
        let action = app.buttons["fold-action"].firstMatch
        locate(action)
        shot("fold-ready")
        tap("fold-action")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout:5))
        shot("fold-confirm")
        app.alerts.buttons["Cancel"].firstMatch.tap()
        tap("fold-action")
        app.alerts.buttons["Fold / unfold equipment"].firstMatch.tap()
        let refresh = app.buttons["fold-refresh"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout:5))
        XCTAssertFalse(refresh.isEnabled)
        XCTAssertFalse(action.exists)
        shot("fold-wait")
        let timeout = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:refresh)
        XCTAssertEqual(XCTWaiter.wait(for:[timeout],timeout:12),.completed)
        XCTAssertFalse(action.exists)
        shot("fold-timeout")
        tap("fold-refresh")
        Thread.sleep(forTimeInterval:2)
        XCTAssertTrue(refresh.isEnabled)
        XCTAssertFalse(action.exists)
        shot("fold-unknown")
    }

    func testFinishCompletedPlanAndRetryOnce() {
        launch(["-demoFixture","-shortProgram","-pipTrace","-failOneSave","-delayCompletedSave"])
        tap("source-1")
        tap("plan-training-test")
        tap("start-plan")
        waitForClock()
        let original = field("id")
        let finish = app.buttons["finish-completed"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout:46))
        XCTAssertEqual(clock.label,"00:00:35")
        let writes = field("writes")
        tap("finish-completed")
        XCTAssertEqual(finish.label,"Saving…")
        XCTAssertFalse(finish.isEnabled)
        let more = app.buttons["continue-manual"].firstMatch
        XCTAssertTrue(more.exists)
        XCTAssertFalse(more.isEnabled)
        XCTAssertFalse(app.buttons["reconnect"].firstMatch.exists)
        shot("plan-completion-saving")
        XCTAssertTrue(app.descendants(matching:.any)["completion-error"].firstMatch.waitForExistence(timeout:6))
        XCTAssertEqual(field("id"),original)
        XCTAssertEqual(field("writes"),writes)
        XCTAssertEqual(clock.label,"00:00:35")
        XCTAssertTrue(finish.isEnabled)
        XCTAssertTrue(more.isEnabled)
        shot("plan-completion-retry")
        tap("finish-completed")
        XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:8))
        shot("plan-completion-saved")
        tap("close-report")
        app.terminate()
        app.launch()
        tap("History")
        let stored = app.buttons.matching(identifier:"record-"+original)
        XCTAssertTrue(stored.firstMatch.waitForExistence(timeout:8))
        XCTAssertEqual(stored.count,1)
    }

    func testSaveRollbackRetryAndRestart() {
        launch(["-demoFixture","-pipTrace","-failOneSave","-exportTest"])
        print("SOAK_STORE",app.launchEnvironment["OPENMOBI_TEST_STORE"] ?? "")
        tap("start")
        waitForClock()
        let session = field("id")
        tap("leave-workout")
        tap("Settings")
        XCTAssertFalse(app.buttons["current-user"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["edit-current"].firstMatch.isEnabled)
        shot("running-identity-lock")
        tap("return-workout")
        tap("finish")
        tap("save")
        let error = app.alerts.firstMatch
        XCTAssertTrue(error.waitForExistence(timeout:8))
        shot("rollback-error")
        error.buttons.firstMatch.tap()
        waitForClock()
        XCTAssertEqual(field("id"),session)
        XCTAssertEqual(field("running"),"false")
        let frozen = clock.label
        let tail = field("point")
        tap("leave-workout")
        tap("History")
        XCTAssertFalse(app.buttons["current-user"].firstMatch.isEnabled)
        XCTAssertTrue(app.staticTexts["history-empty"].firstMatch.waitForExistence(timeout:6))
        shot("rollback-no-record")
        tap("return-workout")
        XCTAssertEqual(clock.label,frozen)
        XCTAssertEqual(field("point"),tail)
        XCTAssertEqual(field("writes"),"0")
        shot("rollback-retry")
        tap("finish")
        tap("save")
        tap("close-report")
        app.terminate()
        app.launch()
        tap("History")
        locate(records.firstMatch)
        XCTAssertEqual(records.count,1)
        XCTAssertEqual(records.firstMatch.identifier,"record-"+session)
        XCTAssertTrue(app.buttons["current-user"].firstMatch.isEnabled)
        shot("rollback-unique-after-restart")
    }

    func testConfirmOnceThenRemember() {
        launch(["-demoFixture","-pipTrace"])
        tap("Settings")
        menu("setting-identity","Once per app use")
        app.terminate()
        app.launch()
        tap("start")
        XCTAssertTrue(app.buttons["confirm-user"].waitForExistence(timeout:8))
        shot("once-per-launch")
        tap("Cancel")
        XCTAssertFalse(clock.exists)
        tap("start")
        tap("confirm-user")
        waitForClock()
        let first = field("id")
        tap("finish")
        tap("save")
        tap("close-report")
        tap("start")
        waitForClock()
        XCTAssertNotEqual(field("id"),first)
        XCTAssertFalse(app.buttons["confirm-user"].exists)
        shot("once-second-record")
        tap("finish")
        tap("save")
        tap("close-report")
        tap("Settings")
        menu("setting-identity","Remember the last user")
        app.terminate()
        app.launch()
        tap("start")
        waitForClock()
        XCTAssertFalse(app.buttons["confirm-user"].exists)
        shot("remember-after-restart")
        tap("finish")
        tap("save")
        tap("close-report")
    }

    func testSwitchLanguageDuringPausedPlan() {
        launch(["-demoFixture","-pipTrace"])
        tap("plan-steady20_elliptical")
        tap("start-plan")
        waitForClock()
        let session = field("id")
        Thread.sleep(forTimeInterval:2)
        tap("pause")
        let paused = clock.label, point = field("point"), writes = field("writes")
        var settings = "Settings"
        for (code,title,next,back,policy,plan) in [
            ("en","English","Settings","Return to workout","Remember the last user","Steady · 20"),
            ("zh-Hans","简体中文","设置","返回训练","记住上次用户","匀速 · 20 分钟"),
            ("zh-Hant","繁體中文","設定","返回訓練","記住上次使用者","勻速 · 20 分鐘"),
            ("ja","日本語","設定","トレーニングに戻る","前回のユーザーを記憶","一定ペース・20 分"),
            ("ko","한국어","설정","운동으로 돌아가기","마지막 사용자 기억","일정 페이스 · 20분"),
            ("de","Deutsch","Optionen","Zum Training","Letzten Benutzer merken","Gleichmäßig · 20")
        ] {
            tap("leave-workout")
            tap(settings)
            menu("setting-language",title)
            settings = next
            XCTAssertTrue(app.buttons[settings].firstMatch.waitForExistence(timeout:6),code)
            shot(code+"-settings-paused")
            for (id,expected) in [("return-workout",back),("setting-identity",policy)] {
                let item = app.descendants(matching:.any)[id].firstMatch
                XCTAssertTrue(item.waitForExistence(timeout:5),id)
                XCTAssertTrue((item.label+" "+(item.value as? String ?? "")).contains(expected),item.description)
            }
            tap("return-workout")
            waitForClock()
            XCTAssertEqual(app.staticTexts["active-plan-name"].firstMatch.label,plan)
            XCTAssertEqual(field("id"),session)
            XCTAssertEqual(field("point"),point)
            XCTAssertEqual(field("writes"),writes)
            XCTAssertEqual(field("running"),"false")
            XCTAssertEqual(clock.label,paused)
            shot(code+"-paused")
        }
        tap("finish")
        tap("save")
        tap("close-report")
    }

    func testEquipmentFilterAndMismatch() {
        launch(["-demoFixture","-pipTrace"])
        for title in ["Jump rope","Dumbbell"] {
            menu("plan-equipment",title)
            let free = app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'This equipment supports free'")).firstMatch
            locate(free)
            XCTAssertFalse(app.buttons["new-plan"].exists)
            shot("free-only-"+title.replacingOccurrences(of:" ",with:"-"))
        }
        menu("plan-equipment","Bike")
        tap("plan-warmup_bike")
        XCTAssertTrue(app.staticTexts["Plan and equipment do not match"].firstMatch.waitForExistence(timeout:6))
        shot("mismatch")
        tap("start-plan")
        XCTAssertTrue(app.switches["demo"].firstMatch.waitForExistence(timeout:7))
        XCTAssertFalse(clock.exists)
        tap("Train")
        locate(app.buttons["plan-warmup_bike"].firstMatch)
        shot("selection-preserved")
    }

    func testReadOnlySmallEquipment() throws {
        // XCUI reads the expanded, localized accessibility value. The chart
        // below and DashboardTests independently check the compact units.
        for (name,count,live,spoken) in [("Rope","jump_count","jump_rate","120 per minute"),("Dumbbell","repetitions","load_weight","12.0 kilograms")] {
            launch(["-demoFixture","-fixture"+name,"-pipTrace"])
            tap("start")
            waitForClock()
            let session = field("id")
            func metric(_ key:String) -> XCUIElement {
                app.descendants(matching:.any)["metric-"+key].firstMatch
            }
            let total = metric(count)
            locate(total)
            Thread.sleep(forTimeInterval:3)
            let first = try XCTUnwrap(Int(total.value as? String ?? ""))
            XCTAssertTrue((1..<60).contains(first))
            XCTAssertEqual(metric(live).value as? String,spoken)
            XCTAssertFalse(app.buttons["more"].exists)
            XCTAssertFalse(app.switches["automatic"].exists)
            shot(name+"-active")
            tap("pause")
            let frozen = total.value as? String
            Thread.sleep(forTimeInterval:3)
            XCTAssertEqual(total.value as? String,frozen)
            XCTAssertEqual(field("running"),"false")
            shot(name+"-paused")
            tap("read-only-level-help")
            let info = app.alerts.firstMatch
            XCTAssertTrue(info.waitForExistence(timeout:5))
            XCTAssertTrue(info.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "Monitoring only")).firstMatch.exists)
            shot(name+"-help")
            info.buttons["Close"].tap()
            XCTAssertTrue(app.buttons["read-only-level-help"].waitForExistence(timeout:5))
            XCTAssertFalse(app.sliders["level-slider"].exists)
            XCTAssertFalse(app.buttons["edit-presets"].exists)
            XCTAssertEqual(total.value as? String,frozen)
            XCTAssertEqual(field("writes"),"0")
            tap("pause")
            Thread.sleep(forTimeInterval:3)
            XCTAssertGreaterThan(try XCTUnwrap(Int(total.value as? String ?? "")),first)
            if name == "Rope" {
                tap("next-metrics")
                locate(metric("continuous_jumps"))
                XCTAssertNotNil(Int(metric("jump_interruptions").value as? String ?? ""))
                shot(name+"-interruptions")
            }
            let series = app.staticTexts["live-series"].firstMatch
            locate(series)
            XCTAssertEqual(series.label,name == "Rope" ? "Jump rate · /min" : "Weight · kg")
            shot(name+"-series")
            XCTAssertEqual(field("id"),session)
            XCTAssertEqual(field("writes"),"0")
            tap("finish")
            tap("save")
            XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:10))
            shot(name+"-report")
            tap("close-report")
            app.terminate()
            app.launch()
            tap("History")
            let saved = app.buttons.matching(identifier:"record-"+session)
            // The missing-energy explanation can push the first saved
            // workout beyond the rows materialised by the history List.
            locate(saved.firstMatch)
            XCTAssertEqual(saved.count,1)
            XCTAssertEqual(records.count,1)
            shot(name+"-history")
            saved.firstMatch.tap()
            XCTAssertTrue(app.buttons["record-more"].firstMatch.waitForExistence(timeout:10))
            shot(name+"-reopened")
            app.terminate()
        }
    }

    func testDemoMachineChoiceAndSwitchHaveDistinctDestinations() {
        launch(["-languageFixture","-emptyScanFixture"])
        let start = app.buttons["start"].firstMatch
        XCTAssertFalse(start.exists)
        tap("Devices")
        let toggle = app.switches["demo"].firstMatch
        locate(toggle)
        XCTAssertEqual(toggle.value as? String,"0")
        shot("demo-before-choice")
        menu("demo-machine","Bike")
        let enabled = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:toggle)
        XCTAssertEqual(XCTWaiter.wait(for:[enabled],timeout:6),.completed)
        XCTAssertFalse(app.buttons["scan"].firstMatch.exists)
        XCTAssertFalse(start.exists)
        let picker = app.buttons["demo-machine"].firstMatch
        locate(picker)
        XCTAssertTrue(picker.label.contains("Bike"),picker.label)
        shot("demo-bike-on-devices")
        func change() {
            locate(toggle,up:false)
            toggle.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
        }
        change()
        XCTAssertTrue(app.buttons["scan"].firstMatch.waitForExistence(timeout:6))
        XCTAssertEqual(toggle.value as? String,"0")
        shot("demo-off-real")
        change()
        XCTAssertTrue(start.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["control-only"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Demo mode"].exists)
        shot("demo-on-train")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["connect"].firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(start.exists)
        XCTAssertFalse(app.staticTexts["Demo mode"].exists)
        shot("demo-restarted-real")
    }

    func testReadOnlyStagedMachines() {
        launch(["-demoFixture","-pipTrace"])
        for (name,key,metric) in [("Rower","rower","stroke_rate"),("Treadmill","treadmill","speed")] {
            tap("Devices")
            menu("demo-machine",name)
            tap("Train")
            tap("control-only")
            let manual = app.staticTexts["manual-guidance"].firstMatch
            locate(manual)
            XCTAssertTrue(manual.label.contains(name == "Rower" ? "stroke rate" : "never starts"))
            XCTAssertFalse(app.buttons["more"].exists)
            XCTAssertFalse(app.sliders["level-slider"].exists)
            shot(key+"-read-only")
            tap("exit-control")
            tap("plan-warmup_"+key)
            shot(key+"-guide")
            tap("start-plan")
            waitForClock()
            let session = field("id")
            let tile = app.descendants(matching:.any)["metric-"+metric].firstMatch
            locate(tile)
            Thread.sleep(forTimeInterval:2)
            XCTAssertFalse(app.buttons["more"].exists)
            XCTAssertFalse(app.switches["automatic"].exists)
            XCTAssertEqual(field("writes"),"0")
            shot(key+"-metrics")
            tap("next-metrics")
            shot(key+"-metrics-two")
            tap("leave-workout")
            let banner = app.buttons["return-workout"].firstMatch
            XCTAssertTrue(banner.waitForExistence(timeout:6))
            XCTAssertTrue(banner.label.contains(name),banner.label)
            XCTAssertTrue(banner.label.filter({ !$0.isWhitespace }).contains("1/4"),banner.label)
            shot(key+"-banner")
            tap("return-workout")
            XCTAssertEqual(field("id"),session)
            XCTAssertEqual(field("writes"),"0")
            tap("finish")
            tap("save")
            XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:12))
            shot(key+"-report")
            tap("close-report")
        }
    }
}
