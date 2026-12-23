import XCTest

// Explicit "backup" mode only. Use the local simulator Files provider and a new
// filename. Never accept a replace dialog or choose a cloud destination.
final class BackupUITests:XCTestCase {
    private let app = XCUIApplication()
    private func shot(_ key:String) {
        Thread.sleep(forTimeInterval:0.6)
        let snap = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        snap.name = key
        snap.lifetime = .keepAlways
        add(snap)
    }
    private func tap(_ id:String) {
        let b = app.buttons[id].firstMatch
        for _ in 0..<5 {
            if b.waitForExistence(timeout:2),b.isHittable { b.tap();return }
            app.swipeUp()
        }
        XCTFail("Inaccessible button "+id)
    }
    func testLocalBackupAndDuplicatePreview() throws {
        continueAfterFailure = false
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-demoFixture","-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:12))
        tap("start")
        XCTAssertTrue(app.buttons["finish"].waitForExistence(timeout:8))
        Thread.sleep(forTimeInterval:4)
        tap("finish")
        tap("save")
        tap("close-report")
        tap("Settings")
        tap("setting-data")
        shot("data-before")
        let begin = Int(Date().timeIntervalSince1970)
        tap("export-backup")
        let save = app.buttons["Save"].firstMatch
        let shown = save.waitForExistence(timeout:15)
        shot("export-local")
        XCTAssertTrue(shown)
        let title = app.descendants(matching:.any).matching(NSPredicate(format:"label == 'On My iPhone' OR label == 'On My iPad'")).firstMatch
        XCTAssertTrue(title.exists,"Requires the local Files destination")
        // Files can collapse the floating filename field in a long folder.
        // Only accept the new timestamped zip from this export. Do not
        // select an older backup by its position in Recents.
        let latest = Int(Date().timeIntervalSince1970)
        XCTAssertTrue((0...45).contains(latest-begin))
        let candidates = (begin...latest).map { "OpenMOBI-backup-"+String($0) }
        let possible = NSCompoundPredicate(orPredicateWithSubpredicates:candidates.map {
            NSPredicate(format:"label BEGINSWITH %@", $0)
        })
        var selected:String?
        let nameField = app.textFields.firstMatch
        if nameField.waitForExistence(timeout:3) {
            let value = try XCTUnwrap(nameField.value as? String)
            let base = (value as NSString).deletingPathExtension
            XCTAssertTrue(candidates.contains(base),base)
            selected = base
        }
        XCTAssertEqual(app.cells.matching(possible).count,0)
        XCTAssertTrue(title.exists && save.isHittable)
        print("LOCAL_TARGET",begin,latest,"field",selected != nil)
        save.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout:15))
        shot("backup-saved")
        close.tap()
        func preview() {
            tap("import-backup")
            let matches = app.descendants(matching:.any).matching(possible)
            if !matches.firstMatch.waitForExistence(timeout:6) {
                let recent = app.buttons["Recents"].firstMatch
                if recent.isHittable { recent.tap() }
            }
            shot("import-local")
            XCTAssertTrue(matches.firstMatch.waitForExistence(timeout:6))
            // A Files cell can append a date and size to its spoken label.
            // Reject suffixes such as " 2.zip" left by a previous export.
            let exact = matches.allElementsBoundByIndex.compactMap { element -> (String,XCUIElement)? in
                let name = element.label.prefix { $0 != "," && !$0.isNewline }
                guard let key = candidates.first(where:{ name == $0 || name == $0+".zip" }) else { return nil }
                return (key,element)
            }
            guard Set(exact.map { $0.0 }).count == 1,let (filename,entry) = exact.first else {
                XCTFail("No unique new local backup"); return
            }
            if let previous = selected { XCTAssertEqual(previous,filename) }
            selected = filename
            print("LOCAL_REOPEN",filename)
            XCTAssertTrue(entry.waitForExistence(timeout:6),filename)
            entry.tap()
            XCTAssertTrue(app.buttons["confirm-restore"].waitForExistence(timeout:20))
        }
        preview()
        shot("import-preview")
        let profile = app.switches["backup-overwrite"].firstMatch
        let common = app.switches["group-DEVICES"].firstMatch
        func checkOptions(_ personal:String,_ shared:String) {
            XCTAssertEqual(profile.value as? String,personal)
            XCTAssertEqual(common.value as? String,shared)
        }
        checkOptions("0","0")
        XCTAssertTrue(common.label.contains("identity checks"),common.label)
        func toggle(_ option:XCUIElement) {
            XCTAssertTrue(option.isHittable)
            option.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5))
                .withOffset(CGVector(dx:-26,dy:0)).tap()
        }
        toggle(profile)
        checkOptions("1","0")
        toggle(common)
        checkOptions("1","1")
        shot("import-both-selected")
        tap("Cancel")
        preview()
        checkOptions("0","0")
        shot("import-after-cancel")
        tap("confirm-restore")
        XCTAssertTrue(close.waitForExistence(timeout:15))
        shot("backup-imported")
        close.tap()
        app.terminate()
        app.launch()
        tap("History")
        shot("backup-reopened")
        let records = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'record-'"))
        if !records.firstMatch.isHittable { app.swipeUp() }
        XCTAssertEqual(records.count,1)
    }
}

// The companion Files folder contains only the application's light and dark
// logos. This test never enumerates or requests access to the photo library.
final class AvatarUITests:XCTestCase {
    private let app = XCUIApplication()
    private func tap(_ key:String) {
        let item = app.buttons[key].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:10),key)
        for _ in 0..<3 where !item.isHittable { app.swipeUp() }
        XCTAssertTrue(item.isHittable,key)
        item.tap()
    }
    private func shot(_ name:String) {
        Thread.sleep(forTimeInterval:0.6)
        let file = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        file.name = name
        file.lifetime = .keepAlways
        add(file)
    }
    private func select(_ style:String) {
        tap("avatar-files")
        func named(_ prefix:String) -> XCUIElement {
            app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",prefix)).firstMatch
        }
        func tile(_ name:String) -> XCUIElement {
            app.cells.matching(NSPredicate(format:"identifier BEGINSWITH %@ OR label BEGINSWITH %@",name,name)).firstMatch
        }
        func open(_ tile:XCUIElement) {
            XCTAssertTrue(tile.isHittable)
            tile.tap()
        }
        let folder = tile("OM-QA-Photos")
        let image = tile("OM-QA-"+style)
        if !image.waitForExistence(timeout:2) {
            if !folder.waitForExistence(timeout:2) {
                let browse = app.buttons["Browse"].firstMatch
                if browse.isHittable { browse.tap() }
                let local = named("On My iPhone")
                if local.waitForExistence(timeout:3),local.isHittable { local.tap() }
            }
            XCTAssertTrue(folder.waitForExistence(timeout:6))
            print("LOCAL_CONTAINER",folder.frame)
            open(folder)
            if !image.waitForExistence(timeout:3),folder.isHittable {
                // Some versions of the Files provider return to the root
                // while enumerating a newly registered local app folder.
                let search = app.searchFields.firstMatch
                if search.isHittable && named("On My iPhone").exists {
                    search.tap()
                    search.typeText("OM-QA-"+style+"\n")
                    let local = app.buttons["On My iPhone"].firstMatch
                    if local.isHittable { local.tap() }
                } else {
                    folder.doubleTap()
                }
            }
        }
        XCTAssertTrue(image.waitForExistence(timeout:10))
        open(image)
        let apply = app.buttons["avatar-apply"].firstMatch
        if !apply.waitForExistence(timeout:2) {
            let open = app.buttons["Open"].firstMatch
            if open.isHittable { open.tap() }
        }
        XCTAssertTrue(apply.waitForExistence(timeout:8))
    }
    func testLocalPhotoCancelReplaceAndReopen() {
        continueAfterFailure = false
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = UUID().uuidString
        app.launchArguments = ["-homeFixture","-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        tap("Settings")
        tap("edit-current")
        shot("avatar-fallback")
        select("dark")
        shot("avatar-dark-preview")
        tap("avatar-cancel")
        XCTAssertFalse(app.buttons["avatar-clear"].firstMatch.exists)
        select("light")
        tap("avatar-apply")
        XCTAssertTrue(app.buttons["avatar-clear"].firstMatch.waitForExistence(timeout:4))
        shot("avatar-first")
        select("dark")
        tap("avatar-apply")
        shot("avatar-replaced")
        XCTAssertTrue(app.textFields["user-weight"].exists)
        tap("profile-next")
        XCTAssertTrue(app.buttons["edit-current"].firstMatch.waitForExistence(timeout:8))
        app.terminate()
        app.launch()
        tap("Settings")
        tap("edit-current")
        XCTAssertTrue(app.buttons["avatar-clear"].firstMatch.waitForExistence(timeout:4))
        shot("avatar-reopened")
        tap("avatar-clear")
        tap("profile-next")
        XCTAssertTrue(app.buttons["edit-current"].firstMatch.waitForExistence(timeout:8))
        shot("avatar-initial")
    }
}
