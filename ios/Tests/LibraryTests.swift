import XCTest
@testable import OpenMOBI

final class LibraryTests: XCTestCase {
    @MainActor func testProgramEditSessionKeepsUncommittedStageInOneWindow() throws {
        let plan = Program(title:"Initial",machine:"ELLIPTICAL",owner:"owner")
        var library = UserLibrary()
        library.plans = [plan]
        let first = ProgramEditSession(plan,library:library)
        let second = ProgramEditSession(plan,library:library)
        first.draft.title = "Intervals"
        first.editing = StageEditSession(Stage(target:60))
        first.editing?.draft.target = 45
        first.editing?.resistanceOn = true
        first.editing?.draft.percent = 35
        first.editing?.hintsEdited = true

        let stage = try XCTUnwrap(first.editing)
        XCTAssertTrue(first.existing && stage.changed && stage.hintsEdited && stage.resistanceOn)
        XCTAssertEqual(first.draft.title,"Intervals")
        XCTAssertEqual(first.draft.stages.count,1)
        XCTAssertNil(second.editing)
        XCTAssertEqual(second.draft,plan)
        first.apply(stage.draft)
        first.editing = nil
        XCTAssertEqual(first.draft.stages.map(\.target),[300,45])
        XCTAssertEqual(first.draft.stages.last?.percent,35)
        first.editing = StageEditSession(stage.draft)
        first.editing?.draft.target = 90
        first.editing = nil
        XCTAssertEqual(first.draft.stages.last?.target,45)
        XCTAssertEqual(first.original,plan)
        XCTAssertEqual(library.plans,[plan])
    }

    @MainActor func testSingularRecordingLabels() throws {
        let previous = Catalog.override
        defer { Catalog.override = previous }
        for language in Catalog.languages {
            Catalog.override = language
            XCTAssertNil(demoCountNote(0))
            XCTAssertTrue(try XCTUnwrap(demoCountNote(1)).contains("1"))
            XCTAssertTrue(try XCTUnwrap(demoCountNote(12)).contains("12"))
            XCTAssertTrue(loc("reviewOneRecording").contains("1"))
            XCTAssertNotEqual(loc("oneSession"),"oneSession")
            for count in [1,12] {
                for text in [historyPageText(1,1,count),historyExportDetails(count),legacyPlanNote(count),
                             completionSubtitle("QA",stages:count),packetCounts(received:count,parsed:0)] {
                    XCTAssertTrue(text.contains(String(count)),language + " " + text)
                    XCTAssertFalse(text.contains("%"),language + " " + text)
                }
            }
        }
        Catalog.override = "en"
        XCTAssertEqual(demoCountNote(1),"Includes 1 demo workout.")
        XCTAssertEqual(demoCountNote(2),"Includes 2 demo workouts.")
        XCTAssertEqual(historyPageText(1,1,1),"1 / 1 · 1 record")
        XCTAssertEqual(historyPageText(2,3,25),"2 / 3 · 25 records")
        XCTAssertTrue(historyExportDetails(1).hasPrefix("1 record ·"))
        XCTAssertTrue(legacyPlanNote(1).hasPrefix("1 old plan needs"))
        XCTAssertEqual(completionSubtitle("50% %2$d",stages:1),"50% %2$d · 1 / 1 stage")
        XCTAssertEqual(packetCounts(received:1,parsed:0),"Received 1 packet · parsed 0")
        XCTAssertEqual(packetCounts(received:2,parsed:1),"Received 2 packets · parsed 1")
        Catalog.override = "de"
        XCTAssertEqual(demoCountNote(1),"Enthält 1 Demo-Training.")
        XCTAssertEqual(loc("oneSession"),"Einheit")
        XCTAssertEqual(historyPageText(1,1,1),"1 / 1 · 1 Eintrag")
        XCTAssertTrue(historyExportDetails(1).hasPrefix("1 Aufzeichnung,"))
        XCTAssertTrue(legacyPlanNote(1).hasPrefix("1 alter Plan benötigt"))
        XCTAssertEqual(completionSubtitle("QA",stages:1),"QA · 1 / 1 Phase")
        XCTAssertEqual(packetCounts(received:1,parsed:1),"1 Paket empfangen · 1 verarbeitet")
    }

    func testPresetsAndTranslations() throws {
        let catalog = Catalog.shared
        let plans = catalog.programs
        XCTAssertEqual(plans.count, 70)
        XCTAssertEqual(plans.flatMap(\.stages).count, 440)
        XCTAssertEqual(machines.map { machine in plans.filter { $0.machine == machine }.count }, [21,21,14,14,0,0])
        XCTAssertEqual(plans.first?.id, "warmup_elliptical")
        XCTAssertEqual(plans.first?.stages.compactMap(\.percent), [5,10,15,20])
        XCTAssertEqual(plans.first?.duration, 480)
        XCTAssertTrue(plans.allSatisfy { $0.valid && $0.builtin && $0.owner == nil })
        for lang in Catalog.languages {
            let labels = try XCTUnwrap(catalog.labels[lang])
            XCTAssertFalse(labels.values.contains { $0.contains("\\u00a0") })
            for plan in plans {
                XCTAssertNotNil(catalog.labels[lang]?[try XCTUnwrap(plan.nameKey)])
            }
        }
        let template = try XCTUnwrap(plans.first)
        XCTAssertTrue(template.matches(duration: 1))
        var copy = template.copy(for: freshID())
        XCTAssertTrue(copy.valid)
        XCTAssertNotEqual(template.id, copy.id)
        copy.stages = [Stage(target:1200)]
        XCTAssertTrue(copy.matches(duration: 2))
        copy.stages[0].target = 2400
        XCTAssertTrue(copy.matches(duration: 2))
        copy.stages[0].target = 2401
        XCTAssertTrue(copy.matches(duration: 3))
        copy.stages[0].condition = "STROKES"
        XCTAssertFalse(copy.matches(duration: 3))
        XCTAssertFalse(copy.valid)
        copy.machine = "ROWER"
        XCTAssertTrue(copy.valid)
        copy.stages.append(copy.stages[0])
        XCTAssertFalse(copy.valid)
    }

    func testPersonalSettingsAndAtomicOwnerChecks() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(freshID())
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try History(root: url)
        var lib = try db.library()
        let a = Profile(name: "小林", weight: 55)
        let b = Profile(name: "Sam")
        try lib.save(a)
        try lib.save(b)
        XCTAssertThrowsError(try lib.save(Profile(name: "Ｓａｍ")))
        XCTAssertEqual(a.initial, "林")
        XCTAssertEqual(lib.policy, .each)
        lib.selected = a.id
        lib.preferences.favorites = ["warmup_bike"]
        lib.preferences.displays["BIKE"] = DisplayOptions(selected:.liveMore)
        try lib.save(Program(title: "Test", machine: "BIKE", owner: a.id))
        lib.selected = b.id
        XCTAssertTrue(lib.preferences.favorites.isEmpty)
        XCTAssertTrue(lib.personal.isEmpty)
        try db.writeLibrary(lib)
        XCTAssertEqual(try History(root:url).library(), lib)
        let old = try db.preview(a.id, lib, unassigned: false)
        var item = Workout(device: "Test", machine: "BIKE", family: "DEMO", staged: false)
        item.owner = a.id
        item.startedUser = a.id
        item.startedName = a.name
        item.end = Date()
        try db.commit(item)
        XCTAssertThrowsError(try db.change(.erase, expected: old))
        XCTAssertEqual(try db.library(), lib)
        try db.assign(item.id, to:b.id)
        let retired = try db.change(.retire, expected: old)
        XCTAssertEqual(retired.available, [b])
        XCTAssertThrowsError(try db.change(.erase, expected: old))
        let updated = try db.change(.erase, expected: db.preview(a.id,retired,unassigned:false))
        XCTAssertTrue(updated.plans.isEmpty)
        let record = try XCTUnwrap(db.list().first)
        XCTAssertEqual(record.owner, b.id)
        XCTAssertEqual(record.startedUser, a.id)
        XCTAssertEqual(record.startedName, a.name)
        XCTAssertEqual(updated.current, b)
        XCTAssertTrue(updated.profiles[0].deleted)
    }

    func testRemovalRejectsChangedContentsEvenWithSameIDs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(freshID())
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try History(root:root)
        let other = try History(root:root)
        let person = Profile(name:"Before",weight:65)
        var lib = UserLibrary(profiles:[person],selected:person.id)
        try lib.save(Program(title:"Ride",machine:"BIKE",owner:person.id))
        try db.writeLibrary(lib)
        let initial = try db.preview(person.id,lib,unassigned:false)
        lib.plans[0].stages[0].target = 555
        try other.writeLibrary(lib)
        XCTAssertThrowsError(try db.change(.erase,expected:initial))
        XCTAssertEqual(try db.library(),lib)
        let edited = try db.preview(person.id,lib,unassigned:false)
        lib.profiles[0].name = "After"
        try other.writeLibrary(lib)
        XCTAssertThrowsError(try db.change(.retire,expected:edited))
        let claim = try db.preview(person.id,lib,unassigned:true)
        XCTAssertThrowsError(try db.change(.erase,expected:claim))
        XCTAssertEqual(try other.library(),lib)
        let refreshed = try db.preview(person.id,lib,unassigned:false)
        let erased = try db.change(.erase,expected:refreshed)
        XCTAssertNil(erased.current)
        XCTAssertTrue(erased.plans.isEmpty)
        XCTAssertEqual(try other.library(),erased)
    }

    func testLastUserRetirementCannotRestoreOverAnActiveName() throws {
        let original = Profile(name:"Sam")
        var lib = UserLibrary(profiles:[original],selected:original.id)
        lib.language = "de"
        lib.packetLogs = false
        lib.preferences.imperial = true
        try lib.remove(original.id,erase:false)
        XCTAssertNil(lib.current)
        XCTAssertTrue(lib.available.isEmpty)
        let replacement = Profile(name:"ＳＡＭ")
        try lib.save(replacement)
        lib.selected = replacement.id
        XCTAssertFalse(lib.preferences.imperial)
        XCTAssertThrowsError(try lib.restore(original.id))
        XCTAssertEqual(lib.available,[replacement])
        try lib.remove(replacement.id,erase:true)
        XCTAssertThrowsError(try lib.restore(replacement.id))
        try lib.restore(original.id)
        lib.selected = original.id
        XCTAssertTrue(lib.preferences.imperial)
        XCTAssertEqual(lib.language,"de")
        XCTAssertEqual(lib.packetLogs,false)
    }

    func testUnassignedClaimIsExplicitAndCannotRunDuringRecording() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(freshID())
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try History(root: url)
        var library = UserLibrary()
        let profile = Profile(name:"Test")
        try library.save(profile)
        try db.writeLibrary(library)
        var w = Workout(device:"Equipment",machine:"BIKE",family:"V1",staged:false)
        w.end = Date()
        try db.commit(w)
        let preview = try db.preview(profile.id, library, unassigned:true)
        XCTAssertEqual(preview.sessions, [w.id])
        let active = Workout(device:"Equipment",machine:"ROWER",family:"V1",staged:false)
        try db.commit(active)
        XCTAssertThrowsError(try db.change(.claim, expected:preview))
        try db.remove(active)
        _ = try db.change(.claim, expected:preview)
        XCTAssertEqual(try db.list().first?.owner, profile.id)
        XCTAssertNil(try db.list().first?.startedUser)
        XCTAssertThrowsError(try db.change(.claim, expected:preview))
    }
}

extension LibraryTests {
    func testDeviceNotesCapacityAndPortableIdentifiers() throws {
        var lib = UserLibrary()
        let old = SavedDevice(id:UUID().uuidString,name:"Old",machine:"BIKE",heart:false,local:true)
        lib.remember(old)
        for _ in 1...16 {
            lib.remember(SavedDevice(id:UUID().uuidString,name:"Bike",machine:"BIKE",heart:false,local:true))
        }
        XCTAssertFalse(lib.saved.contains(old))
        XCTAssertThrowsError(try lib.rename(old,note:nil))
        let newest = try XCTUnwrap(lib.saved.last)
        try lib.rename(newest,note:" north ")
        lib.remember(newest)
        XCTAssertEqual(lib.saved.count,16)
        XCTAssertEqual(lib.saved.last?.note,"north")
        lib.remember(SavedDevice(id:"02:00:00:00:00:01",name:"Imported",machine:"HEART",heart:true,note:"watch"))
        let raw = try PortablePreferences.shared(lib)
        var other = UserLibrary()
        try PortablePreferences.restore(raw,groups:[.appearance],library:&other)
        XCTAssertTrue(other.saved.isEmpty)
        try PortablePreferences.restore(raw,groups:[.devices],library:&other)
        XCTAssertEqual(other.saved.count,16)
        XCTAssertEqual(other.saved.compactMap(\.peripheral),[])
        XCTAssertTrue(other.saved.contains { $0.note == "watch" && $0.heart })
        XCTAssertTrue(other.saved.contains { $0.note == "north" && $0.id == newest.id })
        try other.rename(try XCTUnwrap(other.saved.first { $0.heart }),note:nil)
        let updated = try PortablePreferences.shared(other)
        XCTAssertEqual(try PortablePreferences.validate(updated)["saved_devices"] as? String,"[]")
        var p = PersonalSettings()
        p.displays["BIKE"] = DisplayOptions(selected:.liveMore)
        XCTAssertEqual(try PortablePreferences.decode(PortablePreferences.encode(p)).displays,p.displays)
    }
}

extension LibraryTests {
    func testArchiveIsMachineSpecificAndRequiresExplicitImport() throws {
        // Same nested, JSON encoded personal_hints envelope as Android v1.
        let source = #"{"version":1,"target_cadence":26,"personal_hints":"{\"frequency\":{\"ROWER\":{\"enabled\":true,\"lower\":21,\"upper\":30},\"BIKE\":{\"enabled\":true,\"upper\":90}},\"heart\":{\"enabled\":true,\"lower\":104},\"sound\":true,\"vibration\":false}"}"#
        let rowing = try XCTUnwrap(ArchivedPlanHints(source,machine:"ROWER"))
        let biking = try XCTUnwrap(ArchivedPlanHints(source,machine:"BIKE"))
        let values = try XCTUnwrap(rowing.ranges)
        XCTAssertEqual(values.frequency,Bounds(mode:"CUSTOM",lower:21,upper:30))
        XCTAssertEqual(biking.ranges?.frequency,Bounds(mode:"CUSTOM",upper:90))
        XCTAssertEqual(ArchivedPlanHints(source,machine:"TREADMILL")?.ranges?.frequency,Bounds())
        XCTAssertNil(biking.rowingTarget)
        XCTAssertEqual(rowing.rowingTarget,26)
        var draft = Program(title:"Intervals",machine:"ROWER",stages:[Stage(),Stage(kind:"RECOVERY",heart:Bounds())])
        let original = draft
        XCTAssertFalse(draft.sound)
        XCTAssertFalse(draft.frequency.enabled)
        values.apply(to:&draft)
        XCTAssertTrue(draft.valid)
        XCTAssertTrue(draft.sound)
        XCTAssertFalse(draft.vibration)
        XCTAssertEqual(draft.stages,original.stages)
        XCTAssertEqual(draft.stages[0].heart.resolved(draft.heart),Bounds(mode:"CUSTOM",lower:104))
        XCTAssertFalse(draft.stages[1].heart.resolved(draft.heart).enabled)
        XCTAssertFalse(original.heart.enabled)
        XCTAssertNil(ArchivedPlanHints(#"{"version":1}"#,machine:"ROWER"))
        XCTAssertNil(ArchivedPlanHints(#"{"version":1,"target_cadence":301}"#,machine:"ROWER"))
        XCTAssertNil(ArchivedPlanHints(#"{"version":1,"personal_hints":"bad"}"#,machine:"ROWER"))
        XCTAssertNil(ArchivedPlanHints(#"{"version":1,"target_cadence":30}"#,machine:"ROWER")?.ranges)
    }

    func testStageEditorPreservesExistingTargetsWithoutGrantingNewOnes() {
        func options(_ type:String,_ stage:Stage = Stage(),connected:String? = nil) -> StageOptions {
            StageOptions(machine:type,original:stage,connectedMachine:connected,family:"FTMS",scale:connected == nil ? nil : .demo)
        }
        XCTAssertFalse(options("ROWER").resistance)
        XCTAssertFalse(options("ROWER",connected:"BIKE").resistance)
        XCTAssertTrue(options("ROWER",Stage(percent:0)).resistance)
        XCTAssertTrue(options("ROWER",connected:"ROWER").resistance)
        XCTAssertFalse(options("TREADMILL").incline)
        XCTAssertTrue(options("TREADMILL",Stage(incline:-5)).incline)
        XCTAssertTrue(options("TREADMILL",connected:"TREADMILL").incline)
        XCTAssertFalse(options("TREADMILL",connected:"TREADMILL").resistance)
        XCTAssertEqual(options("TREADMILL").rateUnit,"spm")
        XCTAssertEqual(options("TREADMILL").rateKey,"step_rate")
        XCTAssertTrue(options("ELLIPTICAL").resistance)
        XCTAssertEqual(options("BIKE").rateUnit,"rpm")
        XCTAssertTrue(Stage(condition:"STROKES",target:10).valid("ROWER"))
        XCTAssertFalse(Stage(condition:"STROKES",target:10).valid("ELLIPTICAL"))
        XCTAssertFalse(Stage(target:0).valid("BIKE"))
        XCTAssertFalse(Stage(target:86401).valid("BIKE"))
        XCTAssertFalse(Stage(percent:101).valid("BIKE"))
        XCTAssertFalse(Stage(percent:0).valid("TREADMILL"))
        XCTAssertTrue(Stage(condition:"DISTANCE",speed:2.4,incline:-5).valid("TREADMILL"))
        XCTAssertFalse(Stage(speed:.nan).valid("TREADMILL"))
        XCTAssertFalse(Stage(incline:100.01).valid("TREADMILL"))
        XCTAssertFalse(Stage(speed:1).valid("ROWER"))
    }
}

extension LibraryTests {
    func testProfileScaleAndLegacyClassifications() throws {
        let bounds = Bounds(mode:"CUSTOM",lower:15,upper:32)
        XCTAssertEqual(Stage().profileHeight(defaults:bounds),0.7264,accuracy:0.00001)
        let muted = Stage(frequency:Bounds(mode:"OFF",upper:32))
        XCTAssertEqual(muted.profileHeight(defaults:bounds),0.392,accuracy:0.00001)
        XCTAssertEqual(Stage(speed:2.5).profileHeight(defaults:bounds),0.696,accuracy:0.00001)
        XCTAssertEqual(Stage(percent:0).profileHeight(defaults:bounds),0.24,accuracy:0.00001)
        XCTAssertEqual(Stage(percent:100).profileHeight(defaults:bounds),1.0,accuracy:0.00001)
        let user = Profile(name:"Old profile")
        let old = Program(title:"Legacy",owner:user.id,stages:[Stage(percent:35)])
        var lib = UserLibrary(profiles:[user],selected:user.id,plans:[old])
        for machine in machines.prefix(4) {
            let copy = old.copy(for:user.id,machine:machine)
            try lib.save(copy)
            XCTAssertNotEqual(copy.stages[0].id,old.stages[0].id)
            XCTAssertEqual(copy.stages[0].percent,machine == "TREADMILL" ? nil : 35)
            XCTAssertEqual(copy.clonedFrom,old.id)
        }
        XCTAssertEqual(lib.plans.first,old)
        XCTAssertEqual(lib.personal.count,5)
    }
}
