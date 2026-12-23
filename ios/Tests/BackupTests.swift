import XCTest
import UIKit
import SQLite3
@testable import OpenMOBI

final class BackupTests:XCTestCase {
    func testEmptyAndExplicitAndroidDefaultsRoundTripSeparately() throws {
        let empty = try PortablePreferences.envelope([:])
        let decoded = try PortablePreferences.decode(empty)
        XCTAssertTrue(try PortablePreferences.validate(PortablePreferences.encode(decoded)).isEmpty)
        XCTAssertTrue(try PortablePreferences.validate(PortablePreferences.encode(PersonalSettings())).isEmpty)
        var library = UserLibrary()
        XCTAssertTrue(try PortablePreferences.validate(PortablePreferences.shared(library)).isEmpty)
        try PortablePreferences.restore(empty,groups:[.devices],library:&library)
        XCTAssertTrue(try PortablePreferences.validate(PortablePreferences.shared(library)).isEmpty)

        let explicit = try PortablePreferences.envelope(["theme":"system","imperial":false,"favorite_workouts":[String]()])
        XCTAssertEqual(try PortablePreferences.encode(PortablePreferences.decode(explicit)),explicit)
        let common = try PortablePreferences.envelope(["language":"","packet_logs":true,
            "identity_policy":"EACH_RECORDING","saved_devices":"[]"],groups:[.devices])
        try PortablePreferences.restore(common,groups:[.devices],library:&library)
        XCTAssertEqual(try PortablePreferences.shared(library),common)
        var changed = decoded
        changed.imperial = true
        changed.favorites = ["rowingPair037"]
        let values = try PortablePreferences.validate(PortablePreferences.encode(changed))
        XCTAssertEqual(values["imperial"] as? Bool,true)
        XCTAssertEqual(values["favorite_workouts"] as? [String],["rowingPair037"])
        XCTAssertNil(values["theme"])
    }

    func testSharedAndroidSettingsRequireExplicitSelection() throws {
        let disk = try TransferDirectory()
        let store = try History(root:disk.path)
        let user = Profile(name:"QA")
        let original = UserLibrary(profiles:[user],selected:user.id,language:"ja")
        for (policy,expected) in [("STARTUP",IdentityPolicy.startup),("REMEMBER",.remember),("EACH_RECORDING",.each)] {
            let input = #"{"version":2,"groups":["DEVICES"],"values":{"language":"de","packet_logs":false,"identity_policy":"\#(policy)"}}"#
            var library = original
            try PortablePreferences.restore(input,groups:[],library:&library)
            XCTAssertEqual(library,original)
            try PortablePreferences.restore(input,groups:[.devices],library:&library)
            try store.writeLibrary(library)
            let restored = try History(root:disk.path).library()
            XCTAssertEqual(restored.language,"de")
            XCTAssertEqual(restored.policy,expected)
            XCTAssertEqual(restored.packetLogs,false)
            XCTAssertEqual(restored.current,user)
            let fields = try PortablePreferences.validate(PortablePreferences.shared(restored))
            XCTAssertEqual(fields["language"] as? String,"de")
            XCTAssertEqual(fields["identity_policy"] as? String,policy)
            XCTAssertEqual(fields["packet_logs"] as? Bool,false)
        }
    }

    func testPreferencesIsolationAndSixExpandedFields() throws {
        var owner = Profile(name:"QA")
        owner.preferences.metrics["expanded.ROWER"] = MetricCatalog.defaults("ROWER")
        owner.preferences.quickLevels["demo.ELLIPTICAL"] = [4,8,12,18]
        let raw = try PortablePreferences.encode(owner.preferences)
        let decoded = try PortablePreferences.decode(raw)
        XCTAssertEqual(decoded.metrics,owner.preferences.metrics)
        XCTAssertEqual(decoded.quickLevels,owner.preferences.quickLevels)
        var lib = UserLibrary(profiles:[owner],selected:owner.id,language:"de")
        let legacy = #"{"version":1,"groups":["APPEARANCE"],"values":{"theme":"dark","imperial":true,"target_cadence":27}}"#
        try PortablePreferences.restore(legacy,groups:[.appearance],library:&lib)
        XCTAssertEqual(lib.current,owner)
        XCTAssertEqual(lib.language,"de")
        let other = try XCTUnwrap(lib.profiles.first { $0.id == Profile.legacy })
        XCTAssertTrue(other.preferences.imperial)
        XCTAssertEqual(other.preferences.theme,"dark")
        XCTAssertTrue(other.legacyHints?.contains("27") == true)
        XCTAssertThrowsError(try PortablePreferences.decode(PortablePreferences.shared(lib)))
        XCTAssertThrowsError(try PortablePreferences.validate(legacy.replacingOccurrences(of:"27",with:"0")))
    }
    func testLegacyZIPAndBadChecksum() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(freshID())
        try FileManager.default.createDirectory(at:d,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:d) }
        let url = d.appendingPathComponent("archive.zip")
        let writer = try BackupWriter(url)
        try writer.append("manifest.txt",Data("OpenMobi backup 1\n".utf8))
        for name in ["sessions","samples","workouts"] { try writer.append(name+".csv",Data("x\n".utf8)) }
        try writer.finish()
        let parts = try BackupParts.unpack(url,directory:d) { _ in }
        XCTAssertEqual(parts.version,1)
        var data = try Data(contentsOf:url)
        data[43] ^= 1
        try data.write(to:url)
        let dir = d.appendingPathComponent("corrupt")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        XCTAssertThrowsError(try BackupParts.unpack(url,directory:dir) { _ in })
    }
}

extension BackupTests {
    private func dataset(_ root:URL) throws -> (History,Workout) {
        let h = try History(root:root)
        var p = Profile(name:"Test, \'2",weight:64)
        p.preferences.imperial = true
        var plan = Program(title:"Spin",machine:"BIKE",owner:p.id)
        plan.stages = [Stage(target:30)]
        var lib = UserLibrary(profiles:[p],selected:p.id,language:"ko")
        try lib.save(plan)
        try h.writeLibrary(lib)
        var w = Workout(device:"Ride",machine:"BIKE",family:"DEMO",staged:false)
        w.owner = p.id
        w.startedUser = p.id
        w.startedName = p.name
        w.elapsed = 2000
        w.end = w.start.addingTimeInterval(2)
        try h.commit(w,point:Point(id:2000,value:Reading(cadence:52,resistance:4)))
        return (h,w)
    }

    func testTransactionalRestoreAndLocalPriority() throws {
        let scratch = try TransferDirectory(), d = scratch.path
        let (source,w) = try dataset(d.appendingPathComponent("source"))
        let zip = d.appendingPathComponent("out.zip")
        try source.fullBackup(zip,preferences:true)
        let dest = d.appendingPathComponent("target")
        let base = try History(root:dest)
        let current = Profile(name:"Current")
        let original = UserLibrary(profiles:[current],selected:current.id,language:"ja")
        try base.writeLibrary(original)
        let transfer = try BackupTransfer.stage(zip,base:base)
        XCTAssertEqual(transfer.summary,TransferSummary(sessions:1,samples:1,programs:1,profiles:1,added:2))
        XCTAssertEqual(transfer.groups,[.devices])
        for failure in [TransferError.space,.changed] {
            XCTAssertThrowsError(try transfer.restore(into:base,selected:[.devices],finalizing:{ throw failure }))
            XCTAssertEqual(try History(root:dest).library(),original)
            XCTAssertTrue(try base.list().isEmpty)
            XCTAssertEqual(try base.db.count("SELECT count(*) FROM samples"),0)
        }
        XCTAssertThrowsError(try transfer.restore(into:base,finalizing:{ throw CancellationError() }))
        XCTAssertEqual(try base.library(),original)
        XCTAssertEqual(try transfer.restore(into:base,selected:[.devices]),4)
        let again = try History(root:dest)
        var lib = try again.library()
        XCTAssertEqual(lib.current,current)
        XCTAssertEqual(lib.language,"ko")
        XCTAssertTrue(lib.profiles.last?.preferences.imperial == true)
        XCTAssertEqual(try again.points(w).first?.value.cadence,52)
        try lib.remove(try XCTUnwrap(w.owner),erase:false)
        try again.writeLibrary(lib)
        let same = try BackupTransfer.stage(zip,base:again)
        XCTAssertEqual(same.summary.duplicates,2)
        XCTAssertEqual(try same.restore(into:again,overwrite:true),0)
        XCTAssertFalse(try XCTUnwrap(again.library().profiles.last).available)
        XCTAssertEqual(try again.library().current,current)
    }

    func testProfileOverwriteIsIndependentOfSharedSettings() throws {
        let disk = try TransferDirectory()
        let (source,workout) = try dataset(disk.path.appendingPathComponent("source"))
        let zip = disk.path.appendingPathComponent("restore.zip")
        try source.fullBackup(zip,preferences:true)
        let owner = try XCTUnwrap(workout.owner)
        var local = Profile(id:owner,name:"Edited on this device",weight:82)
        local.preferences.quickLevels["demo.BIKE"] = [3,7]
        local.preferences.displays["BIKE"] = DisplayOptions(selected:.liveMore)
        let another = Profile(name:"Unaffected")
        for overwrite in [false,true] {
            for shared in [false,true] {
                let folder = disk.path.appendingPathComponent(freshID())
                let target = try History(root:folder)
                try target.writeLibrary(UserLibrary(profiles:[another,local],selected:owner,policy:.startup,language:"ja"))
                let stage = try BackupTransfer.stage(zip,base:target)
                XCTAssertTrue(stage.sharedSettingsOnly)
                XCTAssertEqual(stage.groups,[.devices])
                XCTAssertThrowsError(try stage.restore(into:target,selected:[.metrics]))
                try stage.restore(into:target,selected:shared ? [.devices] : [],overwrite:overwrite)
                let reopened = try History(root:folder)
                let library = try reopened.library()
                let current = try XCTUnwrap(library.current)
                XCTAssertEqual(current.id,owner)
                XCTAssertEqual(current.name,overwrite ? workout.startedName : local.name)
                XCTAssertEqual(current.weight,overwrite ? 64 : 82)
                XCTAssertEqual(current.preferences.imperial,overwrite)
                XCTAssertEqual(current.preferences.quickLevels,overwrite ? [:] : local.preferences.quickLevels)
                XCTAssertEqual(current.preferences.displays,local.preferences.displays)
                XCTAssertEqual(library.profiles.first { $0.id == another.id },another)
                XCTAssertEqual(library.language,shared ? "ko" : "ja")
                XCTAssertEqual(library.policy,shared ? .each : .startup)
                let records = try reopened.list()
                XCTAssertEqual(records.map(\.id),[workout.id])
                XCTAssertEqual(records.first?.startedName,workout.startedName)
                XCTAssertEqual(try reopened.points(workout).map(\.id),[2000])
            }
        }
    }

    func testConflictAndCSVReferenceChecks() throws {
        let scratch = try TransferDirectory(),d = scratch.path
        let (h,w) = try dataset(d.appendingPathComponent("work"))
        let url = d.appendingPathComponent("samples.csv")
        try h.writeSamples(w,to:url)
        let duplicate = try BackupTransfer.stage(url,base:h)
        XCTAssertEqual(try duplicate.restore(into:h),0)
        let foreign = try History(root:d.appendingPathComponent("other"))
        XCTAssertThrowsError(try BackupTransfer.stage(url,base:foreign))
        let one = Point(id:1000,value:Reading(heart:100))
        let two = Point(id:2000,value:Reading(heart:110))
        try Data(Exchange.samples(w,points:[one,two]).utf8).write(to:url)
        let conflict = try BackupTransfer.stage(url,base:h)
        XCTAssertEqual(conflict.summary.conflicts,1)
        XCTAssertThrowsError(try conflict.restore(into:h))
        XCTAssertEqual(try h.points(w).count,1)
        try Data(Exchange.samples(w,points:[one,one]).utf8).write(to:url)
        XCTAssertThrowsError(try BackupTransfer.stage(url,base:h))
        let active = Workout(device:"Bike",machine:"BIKE",family:"V1",staged:false)
        try h.commit(active)
        XCTAssertThrowsError(try duplicate.restore(into:h))
        XCTAssertThrowsError(try h.fullBackup(d.appendingPathComponent("no.zip"),preferences:true))
    }
}

extension BackupTests {
    @MainActor func testTransparentAvatarHasWhiteBackground() throws {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let clear = UIGraphicsImageRenderer(size:CGSize(width:40,height:20),format:format).pngData { _ in }
        let jpeg = try XCTUnwrap(ProfileEditor.avatarData(clear))
        let image = try XCTUnwrap(UIImage(data:jpeg)?.cgImage)
        let sample = try XCTUnwrap(CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:1,
                                            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue))
        sample.draw(image,in:CGRect(x:0,y:0,width:1,height:1))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(sample.data).load(as:UInt8.self),250)
    }

    @MainActor func testAvatarCropAndDiskFullRestoreThenRetry() throws {
        let scratch = try TransferDirectory(), d = scratch.path
        let (source,_) = try dataset(d.appendingPathComponent("source"))
        let image = UIGraphicsImageRenderer(size:CGSize(width:600,height:300)).pngData { canvas in
            UIColor.systemOrange.setFill()
            canvas.fill(CGRect(x:0,y:0,width:600,height:300))
            UIColor.systemBlue.setFill()
            canvas.fill(CGRect(x:150,y:0,width:300,height:300))
        }
        XCTAssertThrowsError(try Profile.reference(image))
        XCTAssertNil(ProfileEditor.avatarData(Data("not an image".utf8)))
        let photo = try XCTUnwrap(ProfileEditor.avatarData(image))
        let url = d.appendingPathComponent("avatar.png")
        try image.write(to:url)
        XCTAssertEqual(try ProfileEditor.avatarFile(url),photo)
        let oversized = try FileHandle(forWritingTo:url)
        try oversized.truncate(atOffset:20*1024*1024+1)
        try oversized.close()
        XCTAssertNil(try ProfileEditor.avatarFile(url))
        let cropped = try XCTUnwrap(UIImage(data:photo)?.cgImage)
        XCTAssertEqual(cropped.width,512)
        XCTAssertEqual(cropped.height,512)
        XCTAssertEqual(try Profile.reference(photo).count,68)
        var lib = try source.library()
        lib.profiles[0].avatar = photo
        lib.profiles.append(Profile(name:"Shared photo",avatar:photo))
        try source.writeLibrary(lib)
        let zip = d.appendingPathComponent("people.zip")
        try source.fullBackup(zip,preferences:false)
        let dest = d.appendingPathComponent("target")
        let h = try History(root:dest)
        let original = UserLibrary(profiles:[Profile(name:"Prior")])
        try h.writeLibrary(original)
        let transfer = try BackupTransfer.stage(zip,base:h)
        let pages = try h.db.count("PRAGMA main.page_count")
        XCTAssertEqual(try h.db.count("PRAGMA main.max_page_count=\(pages)"),pages)
        XCTAssertThrowsError(try transfer.restore(into:h)) { error in
            XCTAssertEqual((error as? Database.Failure)?.code,SQLITE_FULL)
            let ui = TransferModel()
            ui.error(error)
            XCTAssertEqual(ui.message,"backup_space")
        }
        let reopened = try History(root:dest)
        XCTAssertEqual(try reopened.library(),original)
        XCTAssertTrue(try reopened.list().isEmpty)
        XCTAssertEqual(try reopened.db.count("SELECT count(*) FROM samples"),0)
        try h.db.execute("PRAGMA main.max_page_count=10000")
        XCTAssertEqual(try transfer.restore(into:h),5)
        XCTAssertEqual(try reopened.library().profiles.map(\.avatar),[nil,photo,photo])
        XCTAssertEqual(try reopened.list().count,1)
        XCTAssertEqual(try reopened.db.count("SELECT count(*) FROM samples"),1)
    }

    func testHistoricalAndroidFormatsAndUnclassifiedWorkout() throws {
        let scratch = try TransferDirectory(), d = scratch.path
        let id = "f1757403-a0d3-4ede-9a9e-590ad9f3bb51"
        let header = "schema,session_id,start_utc,end_utc,time_zone,device,machine,protocol,elapsed_ms,distance_m,simulated,status,calories_kcal,calories_estimated,distance_estimated,weight_kg,met,workout_id,workout_title,archived,energy_model,owner_user_id,started_user_id,started_user_name,weight_source,met_source,workout_snapshot,capability_snapshot,identity_version,owner_history,entered_stage_ids"
        let fields = "\(id),2024-01-01T01:02:03Z,2024-01-01T01:03:03Z,UTC,'Bike,BIKE,V1,60000,210.5,false,stopped,5.25,true,false,70,5,'free,'Free,false,met,,,',legacy,legacy,',',0,','"
        let samples = "schema,session_id,elapsed_ms,cadence_rpm,resistance,speed_mps,distance_m,heart_bpm,power_w,strokes,calories_kcal,incline_percent,stride_m,force_n,step_rate,step_count,target_cadence,power_estimated"
        let point = "\(id),1000,53,0,3,3,98,34,,0.2,,,,,,55,true"
        let plans = "schema,workout_id,title,step_index,condition,target,resistance_percent\n1,legacy01,'Intervals,0,TIME,60,15\n"
        func csv(_ columns:String,_ values:String,_ shape:(Int,Int)) -> Data {
            let (schema,width) = shape
            func take(_ s:String) -> String {
                s.components(separatedBy:",").prefix(width).joined(separator:",")+"\r\n"
            }
            return Data((take(columns)+take("\(schema),"+values)).utf8)
        }
        for version in 1...7 {
            let zip = d.appendingPathComponent("\(version).zip")
            let writer = try BackupWriter(zip)
            let brand = version < 3 ? "OpenMobi" : "OpenMOBI"
            try writer.append("manifest.txt",Data("\(brand) backup \(version)\n".utf8))
            let kind = [(1,12),(2,17),(4,20),(5,21),(6,31),(6,31),(6,31)][version-1]
            let sampleKind = [(1,10),(2,17),(3,18)][min(version,3)-1]
            for (name,data) in [("sessions",csv(header,fields,kind)),("samples",csv(samples,point,sampleKind)),("workouts",Data(plans.utf8))] {
                try writer.append(name+(version < 7 ? ".csv" : "/000000.csv"),data)
            }
            try writer.finish()
            let history = try History(root:d.appendingPathComponent("dest-\(version)"))
            let transfer = try BackupTransfer.stage(zip,base:history)
            XCTAssertEqual(try transfer.restore(into:history),4)
            let w = try XCTUnwrap(history.list().first)
            XCTAssertEqual(w.elapsed,60000)
            XCTAssertEqual(w.distance,210.5)
            XCTAssertEqual(w.calories,version < 2 ? nil : 5.25)
            let value = try XCTUnwrap(history.points(w).first?.value)
            XCTAssertEqual(value.resistance,0)
            XCTAssertEqual(value.estimated,version >= 3)
            let plan = try XCTUnwrap(history.library().plans.first)
            XCTAssertEqual(plan.owner,Profile.legacy)
            XCTAssertNil(plan.machine)
            XCTAssertEqual(plan.stages.first?.percent,15)
            let exported = try ProgramIndex.snapshot(Exchange.workouts([plan]))
            XCTAssertEqual(exported.stages.first?.archiveID,"")
            XCTAssertEqual(exported,plan)
            XCTAssertEqual(try BackupTransfer.stage(zip,base:history).restore(into:history),0)
        }
        try checkLegacyStageIdentifiers()
    }

    private func checkLegacyStageIdentifiers() throws {
        let header = "schema,workout_id,title,step_index,condition,target,resistance_percent\n"
        let source = header + "1,legacyPair,'Pair,0,STROKES,32,15\n1,legacyPair,'Pair,1,TIME,45,\n"
        var plan = try ProgramIndex.snapshot(source)
        plan.machine = "ROWER"
        let stored = try JSONDecoder().decode(Program.self,from:JSONEncoder().encode(plan))
        XCTAssertEqual(stored.stages.map(\.archiveID),["",""])
        XCTAssertEqual(try ProgramIndex.snapshot(Exchange.workouts([stored])),stored)
        var edited = stored
        edited.assignMissingStageIDs()
        XCTAssertTrue(edited.stages.allSatisfy { !$0.archiveID.isEmpty })
        XCTAssertTrue(edited.matchesImport(stored))
        XCTAssertFalse(stored.matchesImport(edited))
        edited.stages[0].target += 1
        XCTAssertFalse(edited.matchesImport(stored))
        let classified = stored.copy(for:freshID(),machine:"ROWER")
        XCTAssertTrue(classified.stages.allSatisfy { !$0.archiveID.isEmpty })

        // An explicit ID can have the same text as another step's placeholder.
        var mixed = stored
        mixed.stages[1].id = "legacy-0"
        mixed.stages[1].importedWithoutID = nil
        let parsed = try ProgramIndex.snapshot(Exchange.workouts([mixed]))
        XCTAssertEqual(parsed.stages.map(\.archiveID),["","legacy-0"])
        XCTAssertNotEqual(parsed.stages[0].id,parsed.stages[1].id)
        XCTAssertFalse(stored.matchesImport(parsed))
        XCTAssertEqual(try ProgramIndex.snapshot(Exchange.workouts([parsed])),parsed)
        var explicit = stored
        for i in explicit.stages.indices { explicit.stages[i].importedWithoutID = nil }
        XCTAssertFalse(stored.matchesImport(explicit))
        XCTAssertEqual(try ProgramIndex.snapshot(Exchange.workouts([explicit])),explicit)

        var session = Workout(device:"Rower",machine:"ROWER",family:"DEMO",staged:true,zone:"UTC")
        session.program = stored
        session.position = StageProgress(distance:0,strokes:0)
        var reader = RowReader()
        var checked = false
        try reader.consume(Data(Exchange.sessions(session).utf8),final:true) { cells,line in
            if line == 1 { return }
            let row = try InputRow(cells,line:line,count:33,version:7)
            let snapshot = try ProgramIndex.snapshot(row.string(26))
            XCTAssertEqual(snapshot.stages.map(\.archiveID),stored.stages.map(\.id))
            XCTAssertEqual(row.string(30),snapshot.stages[0].id)
            XCTAssertEqual(try row.session(UTCReader()).0.program,snapshot)
            checked = true
        }
        XCTAssertTrue(checked)
    }
}

extension BackupTests {
    func testFileProgressCancellationAndRetry() async throws {
        let scratch = try TransferDirectory(), d = scratch.path
        let (source,_) = try dataset(d.appendingPathComponent("source"))
        let zip = d.appendingPathComponent("backup.zip")
        let target = d.appendingPathComponent("target")
        let base = try History(root:target)
        func cancelJob(_ work:@escaping () throws -> Void) async {
            let job = Task { try work() }
            do { try await job.value; XCTFail("Expected cancellation") }
            catch { XCTAssertTrue(error is CancellationError,"\(error)") }
        }
        await cancelJob {
            try source.fullBackup(zip,preferences:true) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath:zip.path))
        var sizes = [Int]()
        try source.fullBackup(zip,preferences:true) { sizes.append($0) }
        let bytes = try Data(contentsOf:zip)
        XCTAssertEqual(sizes.last,bytes.count)
        XCTAssertEqual(sizes,sizes.sorted())
        for point in [TransferProgress.bytes(0),.rows(0),.comparing(0)] {
            await cancelJob {
                _ = try BackupTransfer.stage(zip,base:base) { event in
                    switch (point,event) {
                    case (.bytes,.bytes),(.rows,.rows),(.comparing,.comparing):
                        withUnsafeCurrentTask { $0?.cancel() }
                    default: break
                    }
                }
            }
            XCTAssertEqual(try Data(contentsOf:zip),bytes)
            XCTAssertTrue(try History(root:target).list().isEmpty)
        }
        var events = [TransferProgress]()
        let transfer = try BackupTransfer.stage(zip,base:base) { events.append($0) }
        XCTAssertTrue(events.contains(.rows(4)))
        XCTAssertEqual(events.last,.comparing(0))
        await cancelJob {
            try transfer.restore(into:base,progress:{ event in
                if event == .samples(1) { withUnsafeCurrentTask { $0?.cancel() } }
            })
        }
        let check = try History(root:target)
        XCTAssertTrue(try check.list().isEmpty)
        XCTAssertEqual(try check.db.count("SELECT count(*) FROM samples"),0)
        events.removeAll()
        XCTAssertEqual(try transfer.restore(into:base,progress:{ events.append($0) }),4)
        XCTAssertEqual(events,[.comparing(0),.samples(1),.finalizing])
        XCTAssertEqual(try check.list().count,1)
        XCTAssertEqual(try check.db.count("SELECT count(*) FROM samples"),1)
    }
}
