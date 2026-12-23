import XCTest
@testable import OpenMOBI

final class ScanTraceTests:XCTestCase {
    func testBudgetsForConnectionAndIndependentRecovery() {
        var equipment = ConnectionAttempt(id:UUID(),name:"MEH-A",started:0)
        var heart = ConnectionAttempt(id:UUID(),name:"Band",started:5)
        XCTAssertEqual(equipment.enter(.searching,at:0),10_000)
        XCTAssertEqual(equipment.phase.labelKey,"ble_searching_device")
        XCTAssertEqual(equipment.enter(.connecting,at:10_000),20_000)
        XCTAssertEqual(equipment.phase.labelKey,"connecting")
        XCTAssertEqual(heart.enter(.connecting,at:7),20_000)
        let opening = equipment.ticket, pulse = heart.ticket
        XCTAssertEqual(equipment.enter(.discovery,at:29_900),15_000)
        XCTAssertEqual(equipment.phase.labelKey,"ble_discovering")
        XCTAssertEqual(heart.phase.labelKey,"connecting")
        XCTAssertNotEqual(equipment.ticket,opening)
        let services = equipment.ticket
        XCTAssertTrue(equipment.recover(at:44_900))
        XCTAssertNotEqual(equipment.ticket,services)
        XCTAssertEqual(heart.ticket,pulse)
        let backoff = equipment.ticket
        XCTAssertEqual(equipment.enter(.searching,at:45_900),10_000)
        XCTAssertNotEqual(equipment.ticket,backoff)
        XCTAssertEqual(equipment.enter(.connecting,at:55_900),20_000)
        XCTAssertFalse(equipment.recover(at:56_900))
        XCTAssertEqual(equipment.enter(.discovery,at:75_100),14_900)
        XCTAssertEqual(equipment.enter(.setup,at:89_700),300)
        XCTAssertEqual(equipment.phase.labelKey,"ble_initializing")
        XCTAssertEqual(equipment.enter(.setup,at:90_000),0)
        XCTAssertEqual(heart.enter(.setup,at:100),60_000)
        XCTAssertFalse(heart.recover(at:60_100))
        var next = ConnectionAttempt(id:equipment.id,name:equipment.name,started:90_000)
        XCTAssertNotEqual(equipment.ticket,next.ticket)
        XCTAssertFalse(next.recover(at:90_100))
        XCTAssertEqual(next.enter(.connecting,at:179_001),999)
        XCTAssertFalse(next.recover(at:179_001))
        let keys = [ConnectionAttempt.Issue.failed,.timedOut,.subscriptions,.cancelled].map { $0.rawValue }
        XCTAssertEqual(Set(keys).count,4)
        XCTAssertEqual(Set(Catalog.shared.labels.keys),Set(Catalog.languages))
        for labels in Catalog.shared.labels.values {
            for key in keys+["ble_connection_pending_help","ble_searching_device","ble_discovering","ble_initializing","waiting_data_help"] {
                XCTAssertFalse(labels[key]?.isEmpty ?? true,key)
            }
        }
    }

    func testBrowseCannotOverwritePendingAndRateLimitClearsRows() throws {
        var scan = ScanRound<Int>()
        for ms in 0..<4 {
            let token = try XCTUnwrap(scan.begin(now:Int64(ms)))
            scan.see(UUID(),device:1,name:"MB-A",cached:nil,services:[],rssi:-40,round:token)
            XCTAssertNil(scan.begin(now:Int64(ms)))
            XCTAssertEqual(scan.items.count,1)
            XCTAssertEqual(scan.token,token)
            scan.end()
        }
        XCTAssertNil(scan.begin(now:29_999))
        XCTAssertTrue(scan.items.isEmpty)
        XCTAssertEqual(scan.accepted,0)
        XCTAssertNotNil(scan.begin(now:30_000))
    }

    func testFoldReviewRequiresSameStationaryAndVerifiedConnection() throws {
        let ready = FoldSafety(connection:UUID(),position:0,verified:true,connected:true,
                               busy:false,fault:false,motorStopped:true,motion:Reading(speed:0))
        let expected = try XCTUnwrap(ready.review(.idle))
        XCTAssertEqual(expected,ready.review(.idle))
        let other = FoldSafety(connection:UUID(),position:0,verified:true,connected:true,
                               busy:false,fault:false,motorStopped:true,motion:Reading(speed:0))
        XCTAssertNotEqual(expected,other.review(.idle))
        var changed = ready
        changed.position = 1
        XCTAssertNotEqual(expected,changed.review(.idle))
        for state in [FoldReadback.failed,.timedOut,.reading(UUID())] {
            XCTAssertNil(ready.review(state))
        }
        let blocks:[(inout FoldSafety) -> Void] = [
            { $0.connected = false }, { $0.verified = false }, { $0.busy = true }, { $0.fault = true },
            { $0.motorStopped = false }, { $0.position = nil }, { $0.position = 2 },
            { $0.motion = nil }, { $0.motion = Reading() }, { $0.motion = Reading(speed:0.1) },
            { $0.motion = Reading(cadence:10,speed:0) }, { $0.motion = Reading(speed:0,stepRate:5) }
        ]
        for block in blocks {
            var after = ready
            block(&after)
            XCTAssertNil(after.review(.idle))
        }
    }

    func testReadOnlyFoldRefresh() throws {
        var state = FoldReadback.idle
        XCTAssertNil(state.start(available:false))
        XCTAssertEqual(state.message(known:false),"fold_unknown")
        let first = try XCTUnwrap(state.start(available:true))
        XCTAssertNil(state.start(available:true))
        for unrelated in [[3,1],[4,1,1],[3,2,1]] as [[UInt8]] {
            state.receive(Data(unrelated))
            XCTAssertTrue(state.pending)
        }
        state.expire(first)
        XCTAssertEqual(state.message(known:true),"fold_timeout")
        let second = try XCTUnwrap(state.start(available:true))
        state.expire(first)
        XCTAssertEqual(state,.reading(second))
        state.receive(nil)
        XCTAssertEqual(state.message(known:true),"fold_failed")
        state.receive(Data([3,1,10]))
        XCTAssertEqual(state.message(known:false),"fold_unknown")
        let third = try XCTUnwrap(state.start(available:true))
        state.receive(Data([3,1,1]))
        state.expire(third)
        XCTAssertEqual(state.message(known:true),"fold_ready")
    }

    func testSharedScanCorpus() throws {
        let file = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"scan-v037",withExtension:"tsv"))
        let rows = try String(contentsOf:file,encoding:.utf8).split(whereSeparator:\.isNewline).dropFirst()
        XCTAssertEqual(rows.count,66+13)
        var book = ScanRound<Int>()
        let token = try XCTUnwrap(book.begin(now:0))
        var ids = [String:UUID]()
        var multi = Set<String>()
        for (i,line) in rows.enumerated() {
            let values = String(line).components(separatedBy:"\t")
            XCTAssertEqual(values.count,5)
            let key = values[0]
            if i < 66 { XCTAssertNil(ids[key]) } else { multi.insert(key) }
            let id = ids[key] ?? UUID()
            ids[key] = id
            let seen = book.see(id,device:i,name:values[1],cached:nil,
                              services:values[2].components(separatedBy:"+"),rssi:-50,round:token)
            let role = seen.map { $0.heart ? "heart" : "equipment" } ?? "filtered"
            XCTAssertEqual(role,values[3],"row \(i+1)")
            XCTAssertEqual(seen?.name ?? "",values[4],"row \(i+1)")
        }
        XCTAssertEqual(book.reports,79)
        XCTAssertEqual(ids.count,73)
        XCTAssertEqual(multi.count,7)
    }

    func testStandalonePulseEvictionAndReconnect() throws {
        var book = ScanRound<Int>()
        let a = UUID(),b = UUID()
        let first = try XCTUnwrap(book.begin(now:0))
        let single = book.see(a,device:1,name:nil,cached:nil,services:["180D"],rssi:-99,round:first)
        XCTAssertEqual(single?.heart,true)
        book.see(b,device:2,name:"MRH-B",cached:nil,services:["8800"],rssi:-40,round:first)
        let other = book.see(b,device:2,name:nil,cached:"cached name",services:["180d"],rssi:-22,round:first)
        XCTAssertEqual(other?.name,"MRH-B")
        XCTAssertEqual(other?.heart,false)
        for i in 0..<79 { book.see(UUID(),device:i,name:"MB-R",cached:nil,services:[],rssi:-30,round:first) }
        XCTAssertEqual(book.items.count,80)
        XCTAssertFalse(book.items.contains { $0.id == a })
        XCTAssertNil(book.see(a,device:1,name:nil,cached:nil,services:[],rssi:-9,round:first))
        let replaced = book.see(b,device:2,name:"MEH-C",cached:nil,services:[],rssi:-19,round:first)
        XCTAssertEqual(replaced?.name,"MEH-C")
        book.end()
        let next = try XCTUnwrap(book.begin(now:1))
        XCTAssertNil(book.see(b,device:2,name:"MEH-C",cached:nil,services:["8800"],rssi:-21,round:first))
        XCTAssertEqual(book.see(b,device:2,name:nil,cached:nil,services:["180D"],rssi:-20,round:next)?.heart,true)
        XCTAssertEqual(book.reports,1)
        book.end()
        let reconnect = try XCTUnwrap(book.begin(now:2,target:.init(id:a,name:"MRH-1",heart:false)))
        XCTAssertNil(book.see(b,device:2,name:nil,cached:nil,services:[],rssi:-12,round:reconnect))
        let found = book.see(a,device:1,name:nil,cached:nil,services:["180D"],rssi:127,round:reconnect)
        XCTAssertEqual(found?.heart,false)
        XCTAssertEqual(found?.rssi,-127)
        XCTAssertEqual(found?.name,"MRH-1")
        book.end()
        XCTAssertNil(book.see(a,device:1,name:"MB-A",cached:nil,services:[],rssi:-20,round:reconnect))
        XCTAssertNotNil(book.begin(now:3))
        book.end()
        XCTAssertNil(book.begin(now:29999))
        XCTAssertNotNil(book.begin(now:30000))
    }
}

extension ScanTraceTests {
    func testTwoIndependentMeasurementSubscriptions() {
        var equipment = MeasurementSubscriptions<String>()
        var heart = MeasurementSubscriptions<String>()
        equipment.register("2a19",actions:3) // Battery
        equipment.register("2a37",actions:2) // Embedded heart
        equipment.register("8812",actions:3) // Level
        for key in ["2a19","2a37","8812"] {
            equipment.update(key,success:true,expected:true)
        }
        XCTAssertFalse(equipment.finish())
        heart.register("2a37",actions:6)
        heart.update("2a37",success:true,expected:true)
        XCTAssertTrue(heart.finish())
        XCTAssertFalse(heart.receivingMotion(heart:true,last:100,now:100))
        XCTAssertFalse(equipment.receivingMotion(heart:false,last:100,now:100))
        equipment.register("8811",actions:6)
        equipment.register("8813",actions:6)
        equipment.update("8813",success:true,expected:false)
        equipment.update("8811",success:true,expected:true)
        XCTAssertFalse(equipment.finish())
        XCTAssertTrue(equipment.expire())
        XCTAssertFalse(equipment.expire())
        equipment.update("8813",success:true,expected:true)
        XCTAssertFalse(equipment.finish())
        XCTAssertFalse(heart.expire())
        XCTAssertTrue(heart.ready)
        var replacement = MeasurementSubscriptions<String>()
        replacement.register("8811",actions:6)
        replacement.update("8811",success:true,expected:true)
        XCTAssertTrue(replacement.finish())
        XCTAssertFalse(replacement.receivingMotion(heart:false,last:nil,now:100))
        XCTAssertFalse(replacement.receivingMotion(heart:false,last:101,now:100))
        XCTAssertTrue(replacement.receivingMotion(heart:false,last:100,now:5099))
        XCTAssertFalse(replacement.receivingMotion(heart:false,last:100,now:5100))
        heart.update("2a37",success:false,expected:false)
        XCTAssertFalse(heart.ready)
        XCTAssertTrue(heart.failed)
        XCTAssertTrue(replacement.ready)
        replacement.update("2a19",success:false,expected:true)
        XCTAssertFalse(replacement.failed)
        replacement.update("8811",success:false,expected:false)
        XCTAssertTrue(replacement.failed)
        XCTAssertFalse(replacement.receivingMotion(heart:false,last:100,now:110))
        XCTAssertFalse(replacement.ready)
    }

    func testLostSubscriptionWhileWaitingForSetup() {
        var equipment = MeasurementSubscriptions<Int>()
        equipment.register(1,actions:6)
        equipment.register(2,actions:6)
        equipment.update(1,success:true,expected:true)
        equipment.update(1,success:false,expected:false)
        equipment.update(2,success:true,expected:true)
        XCTAssertFalse(equipment.finish())
        XCTAssertTrue(equipment.failed)
        var heart = MeasurementSubscriptions<Int>()
        heart.register(1,actions:6)
        XCTAssertTrue(heart.expire())
        heart.update(1,success:true,expected:true)
        XCTAssertFalse(heart.finish())
        var next = MeasurementSubscriptions<Int>()
        next.register(1,actions:6)
        next.update(1,success:false,expected:true)
        XCTAssertTrue(next.failed)
        XCTAssertFalse(next.finish())
    }
}
