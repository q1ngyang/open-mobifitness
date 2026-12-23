import XCTest
import CryptoKit
@testable import OpenMOBI

// Run with "transfer" on a simulator provisioned with the independent Android
// fixture. The ZIP is test evidence and never part of an application bundle.
final class TransferFixtureTests:XCTestCase {
    func testAndroidArchive() throws {
        let sha = "a87009fe1567a6efdd0f2a25569dab288a7a03f321a60782b3346cad92723ce0"
        let files = FileManager.default
        let fixtures = try files.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
            .appendingPathComponent("OpenMOBI-"+sha)
        let source = fixtures.appendingPathComponent("input.zip")
        let digest = try SHA256.hash(data:Data(contentsOf:source,options:.mappedIfSafe)).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(digest,sha)
        let work = try TransferDirectory()
        let h = try History(root:work.path)
        let person = Profile(name:"QA Transfer")
        try h.writeLibrary(UserLibrary(profiles:[person],selected:person.id,language:"de"))
        let transfer = try BackupTransfer.stage(source,base:h) { progress in
            if case .rows(let count) = progress, count > 0 && count % 50000 == 0 { print("Android rows checked",count) }
        }
        XCTAssertEqual(transfer.summary,TransferSummary(sessions:1,samples:360001,added:1))
        XCTAssertEqual(transfer.groups,[.appearance])
        XCTAssertEqual(try transfer.restore(into:h,selected:[.appearance]),360002)
        let reopened = try History(root:work.path)
        let lib = try reopened.library()
        XCTAssertEqual(lib.current,person)
        XCTAssertEqual(lib.language,"de")
        let migrated = try XCTUnwrap(lib.profiles.first { $0.id == Profile.legacy })
        XCTAssertEqual(migrated.preferences.theme,"dark")
        XCTAssertTrue(migrated.preferences.imperial)
        XCTAssertTrue(migrated.legacyHints?.contains("27") == true)
        let session = try XCTUnwrap(reopened.list().first)
        XCTAssertEqual(session.elapsed,360001000)
        XCTAssertEqual(try reopened.db.count("SELECT count(*) FROM samples"),360001)
        XCTAssertEqual(try reopened.recover(session).recent.count,240)
        let copy = fixtures.appendingPathComponent("return.zip")
        try reopened.fullBackup(copy,preferences:true) { count in
            if count % 5000000 < 500000 { print("iOS ZIP bytes written",count) }
        }
        let duplicate = try BackupTransfer.stage(copy,base:reopened)
        XCTAssertEqual(duplicate.summary.duplicates,1)
        XCTAssertEqual(duplicate.summary.conflicts,0)
        XCTAssertEqual(try duplicate.restore(into:reopened),0)
        XCTAssertEqual(try reopened.db.count("SELECT count(*) FROM samples"),360001)
    }
}

extension TransferFixtureTests {
    func testAndroidCSV() throws {
        let fixtures = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
            .appendingPathComponent("OpenMOBI-CSV")
        func input(_ name:String) throws -> URL {
            let url = fixtures.appendingPathComponent(name+".csv")
            let bytes = try Data(contentsOf:url)
            print(name,SHA256.hash(data:bytes))
            return url
        }
        let work = try TransferDirectory()
        let h = try History(root:work.path)
        let sessions = try input("sessions"), samples = try input("samples")
        XCTAssertThrowsError(try BackupTransfer.stage(samples,base:h))
        var owner:String?
        try RowReader.read(sessions) { row,line in
            if line == 2, row.count == 33 { owner = row[21] }
        }
        let profile = Profile(id:try XCTUnwrap(owner),name:"QA Soak")
        XCTAssertThrowsError(try BackupTransfer.stage(sessions,base:h))
        try h.writeLibrary(UserLibrary(profiles:[profile],selected:profile.id))
        XCTAssertEqual(try BackupTransfer.stage(sessions,base:h).restore(into:h),1)
        let staged = try BackupTransfer.stage(samples,base:h)
        XCTAssertGreaterThan(staged.summary.samples,2000)
        XCTAssertEqual(try staged.restore(into:h),staged.summary.samples)
        let other = try History(root:work.path)
        for input in [sessions,samples] {
            let duplicate = try BackupTransfer.stage(input,base:other)
            XCTAssertEqual(duplicate.summary.conflicts,0)
            XCTAssertEqual(try duplicate.restore(into:other),0)
        }
        let list = try other.list()
        XCTAssertEqual(list.count,1)
        let w = try XCTUnwrap(list.first)
        XCTAssertEqual(w.owner,profile.id)
        XCTAssertEqual(w.family,"V1")
        XCTAssertEqual(w.machine,"ELLIPTICAL")
        XCTAssertFalse(w.demo)
        XCTAssertGreaterThanOrEqual(w.elapsed,3600000)
        XCTAssertEqual(try other.recover(w).recent.count,240)
        XCTAssertEqual(try other.db.count("SELECT count(*) FROM samples"),staged.summary.samples)
        try Data(Exchange.sessions(w).utf8).write(to:fixtures.appendingPathComponent("returned-sessions.csv"),options:.withoutOverwriting)
        try other.writeSamples(w,to:fixtures.appendingPathComponent("returned-samples.csv"))
        print("CSV_PAIR",w.exchangeID,w.elapsed,staged.summary.samples)
    }
}

extension TransferFixtureTests {
    // The Android instrumentation creates input.zip and a SHA-256 sidecar is
    // provisioned alongside it in the test simulator's application cache.
    func testAndroidProfilesAndPlans() throws {
        let root = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
            .appendingPathComponent("OpenMOBI-typed-v037")
        let file = root.appendingPathComponent("input.zip")
        let expected = try String(contentsOf:root.appendingPathComponent("input.sha256"),encoding:.utf8)
            .trimmingCharacters(in:.whitespacesAndNewlines)
        let digest = try SHA256.hash(data:Data(contentsOf:file)).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(expected,digest)
        let scratch = try TransferDirectory()
        let base = try History(root:scratch.path)
        let transfer = try BackupTransfer.stage(file,base:base)
        XCTAssertEqual(transfer.summary,TransferSummary(programs:2,profiles:1,added:2))
        XCTAssertEqual(try transfer.restore(into:base),3)
        let reopened = try History(root:scratch.path)
        let lib = try reopened.library()
        let user = try XCTUnwrap(lib.profiles.first)
        XCTAssertEqual(user.id,"43215767-f45a-42b2-8723-120ead09caf6")
        XCTAssertEqual(user.name,"Mira · 跑步")
        XCTAssertEqual(user.weight,61.5)
        XCTAssertEqual(user.met,6.25)
        XCTAssertEqual(user.metSource,"user")
        XCTAssertEqual(user.createdAt,1704067200123)
        XCTAssertFalse(try XCTUnwrap(user.avatar).isEmpty)
        XCTAssertEqual(user.preferences.theme,"dark")
        XCTAssertTrue(user.preferences.imperial)
        XCTAssertEqual(user.preferences.favorites,["rowingPair037"])
        XCTAssertEqual(user.preferences.metrics["expanded.ROWER"],["distance","calories","stroke_rate","heart_rate","power","pace"])
        XCTAssertEqual(user.preferences.quickLevels["demo.ELLIPTICAL"],[1,4,12,18])
        let row = try XCTUnwrap(lib.plans.first { $0.id == "rowingPair037" })
        XCTAssertEqual(row.title,"Rudern, 划船")
        XCTAssertEqual(row.machine,"ROWER")
        XCTAssertEqual(row.owner,user.id)
        XCTAssertEqual(row.stages.map(\.id),["row-challenge","row-easy"])
        XCTAssertEqual(row.stages.map(\.target),[32,45])
        XCTAssertEqual(row.stages.map(\.condition),["STROKES","TIME"])
        XCTAssertEqual(row.stages.map(\.kind),["TRAINING","RECOVERY"])
        XCTAssertEqual(row.stages.first?.frequency,Bounds(mode:"CUSTOM",lower:18,upper:24))
        XCTAssertEqual(row.stages.first?.heart.mode,"OFF")
        XCTAssertEqual(row.stages.last?.frequency.mode,"FOLLOW_PLAN")
        XCTAssertEqual(row.frequency,Bounds(mode:"CUSTOM",lower:21))
        XCTAssertEqual(row.heart,Bounds(mode:"CUSTOM",upper:141))
        XCTAssertTrue(row.sound)
        XCTAssertFalse(row.vibration)
        let run = try XCTUnwrap(lib.plans.first { $0.id == "tmPair037" })
        XCTAssertEqual(run.title,"1% \"Hügel\"")
        XCTAssertEqual(run.machine,"TREADMILL")
        XCTAssertEqual(run.owner,user.id)
        XCTAssertEqual(run.stages.first?.condition,"DISTANCE")
        XCTAssertEqual(run.stages.first?.target,625.5)
        XCTAssertEqual(run.stages.first?.speed,2.75)
        XCTAssertEqual(run.stages.first?.incline,-1.5)
        XCTAssertEqual(run.stages.first?.heart,Bounds(mode:"CUSTOM",lower:101))
        XCTAssertTrue(run.vibration)
        XCTAssertFalse(run.sound)
        let repeatImport = try BackupTransfer.stage(file,base:reopened)
        XCTAssertEqual(repeatImport.summary.duplicates,2)
        XCTAssertEqual(try repeatImport.restore(into:reopened),0)
        XCTAssertEqual(try reopened.library(),lib)
        XCTAssertEqual(lib.language,"")
        XCTAssertTrue(lib.saved.isEmpty)
        XCTAssertNil(lib.packetLogs)
        let shared = try BackupTransfer.stage(file,base:reopened)
        XCTAssertEqual(shared.groups,[.devices])
        XCTAssertEqual(try shared.restore(into:reopened,selected:[.devices]),0)
        let final = try History(root:scratch.path)
        let prefs = try final.library()
        XCTAssertEqual(prefs.profiles,lib.profiles)
        XCTAssertEqual(prefs.language,"de")
        XCTAssertEqual(prefs.policy,.startup)
        XCTAssertEqual(prefs.packetLogs,false)
        XCTAssertEqual(prefs.saved.map(\.note),["Pulse","Training"])
        XCTAssertEqual(prefs.saved.map(\.heart),[true,false])
        XCTAssertTrue(prefs.saved.allSatisfy { !$0.local && $0.peripheral == nil })
        try final.fullBackup(root.appendingPathComponent("return.zip"),preferences:true)
    }

    func testAndroidReportRows() throws {
        let root = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
            .appendingPathComponent("OpenMOBI-typed-v037")
        let file = root.appendingPathComponent("reports.zip")
        let digest = try SHA256.hash(data:Data(contentsOf:file)).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(digest,"786ff0525d81a52c9e24fdd06918b570af74423bd6f080fe94d2f9a415c6cc10")
        let scratch = try TransferDirectory()
        let base = try History(root:scratch.path)
        let transfer = try BackupTransfer.stage(file,base:base)
        XCTAssertEqual(transfer.summary.sessions,6)
        XCTAssertEqual(transfer.summary.samples,366)
        _ = try transfer.restore(into:base)
        let workouts = try base.list().sorted { $0.start > $1.start }
        XCTAssertEqual(Set(workouts.map(\.machine)),Set(machines))
        var lib = try base.library()
        lib.language = "en"
        for imperial in [false,true] {
            lib.preferences.imperial = imperial
            let file = root.appendingPathComponent(imperial ? "imperial.csv" : "metric.csv")
            try StatisticsReport(workouts,library:lib).write(file,history:base)
            var rows = [[String]]()
            try RowReader.read(file) { cells,_ in rows.append(cells) }
            XCTAssertEqual(rows.count,7)
            XCTAssertTrue(rows.allSatisfy { $0.count == 64 })
            XCTAssertEqual(rows.first?[9],imperial ? "Distance (mi)" : "Distance (km)")
        }
    }
}

#if DEBUG
extension TransferFixtureTests {
    // A full backup exported through Android's document picker. The only
    // non-dataset record was previously claimed without a starting identity.
    func testAndroidCalendarAndClaimedHistory() throws {
        let cache = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
            .appendingPathComponent("OpenMOBI-calendar-v037")
        let input = cache.appendingPathComponent("input.zip")
        let expected = try String(contentsOf:cache.appendingPathComponent("input.sha256"),encoding:.utf8)
            .trimmingCharacters(in:.whitespacesAndNewlines)
        let hash = SHA256.hash(data:try Data(contentsOf:input)).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(hash,expected)
        let temp = try TransferDirectory()
        let db = try History(root:temp.path)
        let staged = try BackupTransfer.stage(input,base:db)
        let summary = TransferSummary(sessions:781,samples:57673,programs:2,profiles:5,removed:1,added:783)
        XCTAssertEqual(staged.summary,summary)
        XCTAssertEqual(try staged.restore(into:db),781+57673+2+5)

        let reopened = try History(root:temp.path)
        let profiles = try reopened.library()
        let records = try reopened.list()
        let builtIn = records.filter { DebugSamples.ids.contains($0.id) }
        XCTAssertEqual(Set(builtIn.map(\.id)),DebugSamples.ids)
        XCTAssertEqual(builtIn.filter { $0.demo }.count,780)
        XCTAssertEqual(builtIn.filter { $0.owner == nil }.count,36)
        XCTAssertEqual(builtIn.filter { $0.owner == DebugSamples.users[3] }.count,72)
        for machine in machines {
            XCTAssertEqual(builtIn.filter { $0.machine == machine && $0.device.contains("/ base/") }.count,108)
        }
        let owner = "43215767-f45a-42b2-8723-120ead09caf6"
        let personal = try XCTUnwrap(records.first { !DebugSamples.ids.contains($0.id) })
        XCTAssertEqual(personal.exchangeID.lowercased(),"da8f8119-7fba-3070-bddf-c8dd45cf4f5d")
        XCTAssertEqual(personal.owner,owner)
        XCTAssertNil(personal.startedUser)
        XCTAssertEqual(personal.identityVersion,0)
        XCTAssertTrue(personal.ownerHistory?.contains(owner) == true)
        XCTAssertEqual(try reopened.summary(personal).samples,61)
        XCTAssertEqual(profiles.plans.filter { $0.owner == owner }.count,2)
        XCTAssertEqual(profiles.profiles.first { $0.id == owner }?.avatar?.count,2376)
        XCTAssertNil(profiles.selected)
        let again = try BackupTransfer.stage(input,base:reopened)
        var duplicates = summary
        duplicates.added = 0
        duplicates.duplicates = 783
        XCTAssertEqual(again.summary,duplicates)
        XCTAssertEqual(try again.restore(into:reopened),0)
        XCTAssertEqual(try reopened.library(),profiles)
        try reopened.fullBackup(cache.appendingPathComponent("return.zip"),preferences:true)

        // Independently generate the built-ins at the Android calendar anchor.
        // Compare the exported fields on the host, outside both implementations.
        let edge = try XCTUnwrap(builtIn.first { $0.device.hasSuffix("/ boundary/0/6") })
        let anchor = try XCTUnwrap(edge.end).addingTimeInterval(60)
        let zone = try XCTUnwrap(TimeZone(identifier:edge.zone))
        let names = try DebugSamples.users.map { uid in try XCTUnwrap(profiles.profiles.first { $0.id == uid }?.name) }
        let native = try TransferDirectory()
        let generated = try History(root:native.path)
        try generated.loadSamples(names:names,at:anchor,zone:zone)
        try generated.fullBackup(cache.appendingPathComponent("native.zip"),preferences:false)

        let preview = try reopened.samplePreview()
        XCTAssertEqual(preview.ids,DebugSamples.ids)
        XCTAssertEqual(preview.remove.count,3)
        XCTAssertTrue(preview.keep.isEmpty)
        try reopened.clearSamples(preview)
        let final = try History(root:temp.path)
        XCTAssertEqual(try final.list().map(\.id),[personal.id])
        XCTAssertEqual(try final.db.count("SELECT count(*) FROM samples"),61)
        XCTAssertEqual(try final.library().plans,profiles.plans)
        XCTAssertEqual(try final.library().available.map(\.id),[owner])
        XCTAssertEqual(try final.list().first?.ownerHistory,personal.ownerHistory)
        print("CALENDAR",hash,summary,duplicates,preview.ids.count)
    }
}
#endif
