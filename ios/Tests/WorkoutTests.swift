import XCTest
@testable import OpenMOBI

final class WorkoutTests: XCTestCase {
    func testPartialAdvertisementsAndRoles() {
        var hints = DiscoveryHints()
        hints.merge(name:"MOBI-E01",services:["FFF0"])
        hints.merge(name:"  ",services:["180D"])
        XCTAssertEqual(hints.advertised,"MOBI-E01")
        XCTAssertFalse(hints.isHeart(name:hints.advertised ?? ""))
        hints.merge(name:"MB-B01",services:[])
        XCTAssertEqual(hints.advertised,"MB-B01")
        for order in [["180d","8800"],["8800","180d"]] {
            hints = DiscoveryHints()
            XCTAssertNil(hints.advertised)
            hints.merge(name:nil,services:[order[0]])
            XCTAssertEqual(hints.isHeart(name:""),order[0]=="180d")
            hints.merge(name:nil,services:[order[1]])
            XCTAssertFalse(hints.isHeart(name:""))
        }
        let blank = DiscoveryHints()
        for name in ["MRH-A","MBH-A","MEH-A","MTH-A"] { XCTAssertTrue(blank.accepts(name:name)) }
        XCTAssertFalse(blank.accepts(name:"AT-X"))
    }

    func testElapsedGapsAndPause() {
        var r = Recorder(Workout(device:"MB-EP",machine:"ELLIPTICAL",family:"DEMO",staged:true))
        let value = Reading(speed:2)
        r.resume(0)
        r.resume(1)
        XCTAssertNotNil(r.sample(value,at:1))
        XCTAssertNil(r.sample(value,at:1.5))
        XCTAssertNotNil(r.sample(value,at:2))
        XCTAssertNil(r.sample(nil,at:3))
        XCTAssertNotNil(r.sample(value,at:4))
        r.pause(5)
        XCTAssertNil(r.sample(value,at:10))
        r.resume(90)
        XCTAssertNotNil(r.sample(value,at:91))
        XCTAssertEqual(r.workout.distance,2)
        XCTAssertEqual(r.workout.elapsed,6000)
        XCTAssertEqual(r.recent.map(\.id),[1000,2000,4000,6000])
    }

    func testRotationJitterKeepsAdjacentSecondsDistinct() {
        var recorder = Recorder(Workout(device:"MB-EP",machine:"ELLIPTICAL",family:"DEMO",staged:false))
        recorder.resume(0)
        for stamp in [11.05,12.76,12.81,13.62,14.62] {
            _ = recorder.sample(Reading(speed:2), at:stamp)
        }
        XCTAssertEqual(recorder.recent.map { $0.id / 1000 },[11,12,13,14])

        // Reproduce the delays measured while leaving the app on iPad.
        // Test both a fresh recording and a resume partway through a second.
        for offset in [0, 886, 999] {
            var w = Workout(device:"fixture",machine:"BIKE",family:"DEMO",staged:false)
            w.elapsed = offset
            var session = Recorder(w)
            XCTAssertNil(session.nextSampleDeadline)
            let start = 123.456
            session.resume(start)
            guard let first = session.nextSampleDeadline else { return XCTFail("No sampling deadline") }
            let delays = [30:0.266,94:0.169,126:0.265]
            for second in 1...128 {
                let tick = first + Double(second - 1) + (delays[second] ?? 0)
                let point = session.sample(Reading(speed:2),at:tick)
                XCTAssertEqual(point.map { $0.id / 1000 },second)
                XCTAssertEqual(point?.id,offset + Int((tick - start) * 1000))
            }
            // A real suspension still leaves a gap. Never backfill readings.
            _ = session.sample(Reading(speed:2),at:first + 130)
            XCTAssertEqual(session.recent.count,129)
            XCTAssertEqual(session.recent.last.map { $0.id / 1000 },131)
            session.pause(first + 130.1)
            XCTAssertNil(session.nextSampleDeadline)
        }
    }

    func testStageAndBoundedBuffer() {
        var r = Recorder(Workout(device:"fixture",machine:"BIKE",family:"DEMO",staged:true))
        r.resume(0)
        for t in 1...3600 {
            XCTAssertNotNil(r.sample(Reading(cadence:60),at:Double(t)))
            if t == 120 { XCTAssertEqual(r.workout.target,70) }
            if t == 480 { XCTAssertEqual(r.workout.target,45) }
            if t == 600 { XCTAssertNil(r.workout.target) }
        }
        XCTAssertEqual(r.recent.count,240)
        XCTAssertEqual(r.workout.elapsed,3_600_000)
    }

    func testFeedback() {
        var status = Feedback(target:0,readable:true)
        XCTAssertEqual(status.phase(at:0),.sending)
        status.sentAt = 1
        XCTAssertEqual(status.phase(at:4),.awaiting)
        XCTAssertEqual(status.phase(at:6),.unconfirmed)
        for machine in ["BIKE","ELLIPTICAL"] {
            XCTAssertEqual(Feedback.unconfirmedHint(machine:machine),"control_pedal_hint")
        }
        for machine in ["ROWER","TREADMILL","JUMP_ROPE","DUMBBELL","UNKNOWN"] {
            XCTAssertEqual(Feedback.unconfirmedHint(machine:machine),"control_no_feedback")
        }
        status.reading = 0
        XCTAssertEqual(status.phase(at:11.701),.matched)
        status.failed = true
        XCTAssertEqual(status.phase(at:12),.failed)
        XCTAssertEqual(Feedback(target:5,readable:false,sentAt:0).phase(at:100),.writeOnly)
    }

    func testSaveReloadExportAndExplicitPruning() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let history = try History(root:root)
        var w = Workout(device:"=test,\"行\"",machine:"BIKE",family:"DEMO",staged:false)
        w.elapsed = 1000
        try history.commit(w,point:Point(id:1000,value:Reading(resistance:0,watts:0)))
        try history.prune(before:.distantFuture)
        let restored = try History(root:root)
        XCTAssertEqual(try restored.list().map(\.id),[w.id])
        let points = try restored.points(w)
        XCTAssertEqual(points.first?.value.resistance,0)
        XCTAssertNil(points.first?.value.cadence)
        w.end = Date()
        try restored.commit(w)
        let csv = Exchange.sessions(w)
        XCTAssertTrue(csv.hasPrefix("\u{feff}schema,"))
        XCTAssertTrue(csv.contains("\"'=test,\"\"行\"\"\""))
        XCTAssertTrue(Exchange.samples(w,points:points).contains("\"6\",\"" + w.id.uuidString))
        try history.prune(before:.distantFuture)
        XCTAssertTrue(try history.list().isEmpty)
    }

    func testRecoveryDiscardsOnlyUncommittedTail() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let stem = "5E66FAE7-1A66-4F81-9C9C-2747C3F173B2"
        let url = root.appendingPathComponent(stem + ".jsonl")
        let header = root.appendingPathComponent(stem + ".json")
        let metadata = Data(#"{"id":"5E66FAE7-1A66-4F81-9C9C-2747C3F173B2","start":818000000.123,"zone":"Asia/Singapore","device":"test","machine":"BIKE","family":"DEMO","staged":false,"elapsed":1000,"estimatedDistance":false}"#.utf8)
        try metadata.write(to: header)
        let damaged = Data("""
        {"id":1000,"value":{"cadence":60,"estimated":false,"resistance":0}}
        {"id":2000,"value":{"cadence":80,"estimated":false}}
        {
        """.utf8)
        try damaged.write(to: url)
        let history = try History(root: root)
        let w = try XCTUnwrap(history.list().first)
        let recovered = try history.recover(w)
        XCTAssertFalse(recovered.running)
        XCTAssertEqual(recovered.recent.map(\.id), [1000])
        XCTAssertEqual(recovered.recent.first?.value.resistance, 0)
        XCTAssertEqual(w.zone, "Asia/Singapore")
        XCTAssertEqual(w.start.timeIntervalSinceReferenceDate, 818000000.123, accuracy: 0.0001)
        XCTAssertTrue(w.demo)
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        XCTAssertEqual(try Data(contentsOf: header), metadata)
        try history.remove(w)
        XCTAssertTrue(try History(root: root).list().isEmpty)
    }

    func testFailedMigrationCanRetryWithoutPartialHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for index in 0...1 {
            var workout = Workout(device: "Fixture", machine: "BIKE", family: "V1", staged: false)
            workout.end = Date()
            workout.elapsed = 240_000
            let stem = root.appendingPathComponent(workout.id.uuidString)
            try JSONEncoder().encode(workout).write(to: stem.appendingPathExtension("json"))
            let sample = stem.appendingPathExtension("jsonl")
            var rows = Data()
            for tick in 1...240 {
                rows.append(Data("{\"id\":\(tick * 1000),\"value\":{\"estimated\":false,\"heart\":120}}\n".utf8))
            }
            if index == 1 {
                try (rows + Data("broken\n".utf8)).write(to: sample)
                XCTAssertThrowsError(try History(root: root))
                let db = try Database(root.appendingPathComponent("history.sqlite"))
                XCTAssertEqual(try db.count("PRAGMA user_version"), 0)
                XCTAssertEqual(try db.count("SELECT count(*) FROM sqlite_master WHERE name='sessions'"), 0)
            }
            try rows.write(to: sample)
        }
        let history = try History(root: root)
        let items = try history.list()
        XCTAssertEqual(items.count, 2)
        for item in items { XCTAssertEqual(try history.points(item).count, 240) }
        XCTAssertThrowsError(try history.prune(before: .distantFuture, confirmed: [items[0].id]))
        XCTAssertEqual(try history.list().count, 2)
        try history.prune(before: .distantFuture, confirmed: Set(items.map(\.id)))
        XCTAssertEqual(try history.db.count("SELECT count(*) FROM samples"), 0)
    }

    func testCheckpointAndPointAreAtomic() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let history = try History(root: root)
        var workout = Workout(device: "A", machine: "BIKE", family: "V1", staged: false)
        workout.elapsed = 1000
        let p = Point(id: 1000, value: Reading(cadence: 0))
        try history.commit(workout, point: p)
        workout.elapsed = 2000
        XCTAssertThrowsError(try history.commit(workout, point: p))
        XCTAssertThrowsError(try history.commit(Workout(device: "B", machine: "BIKE", family: "V1", staged: false)))
        XCTAssertEqual(try history.list().map(\.elapsed), [1000])
        XCTAssertEqual(try history.points(workout).map(\.id), [1000])
    }
}

#if canImport(OpenProtocol)
import OpenProtocol

extension WorkoutTests {
    func testHuanTongSixPeriodicFramesAndNoBacklogAfterInterruption() throws {
        let decoder = AppleDecoder(name:"MOBI-test",discovered:"fff0")
        XCTAssertFalse(decoder.allowsLevel)
        let packet = Data([0,1,0,0x60,0,0,0,0,0,0,0,0])
        XCTAssertTrue(decoder.input(key:"fff1",bytes:bytes(packet),now:0))
        XCTAssertTrue(decoder.allowsLevel)
        XCTAssertFalse(decoder.feedbackExpected)
        var schedule = HuanTongSchedule()
        XCTAssertFalse(schedule.tick(at:0,available:true))
        schedule.start(at:0)
        for index:Int64 in 1...6 {
            let now = index*1000
            XCTAssertFalse(schedule.tick(at:now-1,available:true))
            XCTAssertTrue(schedule.tick(at:now+30,available:true))
            let frame = try XCTUnwrap(decoder.target(level:7))
            XCTAssertEqual((0..<frame.size).map { UInt8(bitPattern:frame.get(index:$0)) },[0x20,0xc1,7,0,0xe8])
            schedule.result(true)
            XCTAssertFalse(schedule.interrupted)
            XCTAssertNil(Reading.decode(decoder.reading(now:now)).resistance)
        }
        XCTAssertTrue(schedule.tick(at:25_000,available:true))
        XCTAssertTrue(schedule.interrupted)
        XCTAssertFalse(schedule.tick(at:25_001,available:true))
        schedule.acknowledge()
        schedule.result(true)
        XCTAssertFalse(schedule.tick(at:26_000,available:false))
        XCTAssertTrue(schedule.interrupted)
        schedule.acknowledge()
        XCTAssertFalse(schedule.tick(at:27_000,available:false))
        XCTAssertFalse(schedule.interrupted)
        XCTAssertTrue(schedule.tick(at:28_000,available:true))
        schedule.result(true)
        XCTAssertTrue(schedule.tick(at:29_000,available:true))
        schedule.result(false)
        XCTAssertTrue(schedule.interrupted)
        decoder.clearUser()
        XCTAssertNil(decoder.target(level:7))
    }

    // Same V1 state bytes and expected targets as ResistanceGattFixture and
    // AutomaticResistanceTest. No link, transport or physical action.
    func testAutomaticWriteOnlyATRBeginsAtMinimumWithoutReportingLevel() throws {
        let decoder = AppleDecoder(name:"AT-R-test",discovered:"ffe0")
        XCTAssertFalse(decoder.allowsLevel)
        let frame = Data([0xab,4,0,10,1,0,1,0,0,0,0,0,0])
        XCTAssertTrue(decoder.input(key:"ffe4",bytes:bytes(frame),now:0))
        XCTAssertTrue(decoder.allowsLevel)
        XCTAssertFalse(decoder.feedbackExpected)
        let range = try XCTUnwrap(decoder.levels)
        let scale = try XCTUnwrap(ResistanceScale(minimum:range.min,maximum:range.max,increment:range.increment))
        XCTAssertEqual(scale.minimum,1)
        XCTAssertEqual(scale.maximum,24)
        var controller = StageController()
        var setpoint:Double?
        var feedback:Feedback?
        var commands = [Int]()
        for second in 1...5 {
            let time = Double(second)
            let next = controller.step(stage:0,goal:24,actual:setpoint,revision:0,feedback:feedback,now:time,scale:scale)
            if let next {
                let command = try XCTUnwrap(decoder.target(level:next))
                XCTAssertEqual(command.size,7)
                commands.append(Int(command.get(index:5)))
                decoder.confirmSetpoint(level:next)
                setpoint = next
                feedback = Feedback(target:next,readable:false,sentAt:time)
            }
            XCTAssertEqual(feedback?.phase(at:time),.writeOnly)
            XCTAssertNil(decoder.freshLevel)
            XCTAssertNil(Reading.decode(decoder.reading(now:Int64(second)*1000)).resistance)
        }
        XCTAssertEqual(commands,[2,3,4])
        decoder.clearUser()
        XCTAssertFalse(decoder.allowsLevel)
        XCTAssertNil(decoder.target(level:5))
    }

    func testAutomaticIgnoresZeroAndSilenceUntilNewV1Field() throws {
        let decoder = AppleDecoder(name:"MB-EP-test",discovered:"ffe0")
        var revision = 0
        var base:Double?
        var feedback:Feedback?
        var controller = StageController()
        var targets = [Double]()
        func tick(_ second:Int,_ level:UInt8?) throws {
            let t = Double(second), ms = Int64(second)*1000
            if let level {
                let frame = Data([0xab,4,0,11,17,0,1,0,0,0,0,0,0,level,0])
                XCTAssertTrue(decoder.input(key:"ffe4",bytes:bytes(frame),now:ms))
                if let fresh = decoder.freshLevel {
                    revision += 1
                    base = fresh.doubleValue
                    feedback?.reading = base
                }
            }
            if let value = controller.step(stage:0,goal:24,actual:base,revision:revision,feedback:feedback,now:t) {
                let command = try XCTUnwrap(decoder.target(level:value))
                XCTAssertEqual(Double(command.get(index:5)),value)
                targets.append(value)
                feedback = Feedback(target:value,readable:true,sentAt:t)
            }
        }
        try tick(1,3)
        for second in 2...21 { try tick(second,0) }
        XCTAssertEqual(revision,1)
        XCTAssertEqual(feedback?.phase(at:21),.unconfirmed)
        XCTAssertNil(Reading.decode(decoder.reading(now:21_000)).resistance)
        XCTAssertEqual(targets,[4])
        try tick(22,3)
        for second in 23...42 { try tick(second,nil) }
        XCTAssertEqual(targets,[4,4])
        try tick(43,4)
        try tick(44,5)
        XCTAssertEqual(targets,[4,4,5])
        try tick(45,nil)
        XCTAssertEqual(targets,[4,4,5,6])
    }

    // Android ProtocolBoundaryTest. The first complete revolution after
    // starting or resuming must count, without extrapolation during silence.
    func testATRMotionClockAcrossResume() throws {
        let decoder = AppleDecoder(name:"AT-R66146",discovered:"ffe0")
        func packet(_ count:UInt8,_ stamp:Int64) -> Metrics {
            let input = Data([0xab,4,1,10,1,100,1,0,0,3,0xe8,0,count])
            XCTAssertTrue(decoder.input(key:"ffe4",bytes:bytes(input),now:stamp))
            return decoder.reading(now:stamp)
        }
        var recorder = Recorder(Workout(device:"AT-R",machine:"BIKE",family:"V1",staged:false))
        recorder.resume(0,raw:packet(100,0))
        decoder.activeSecond()
        let next = packet(101,1000)
        let first = try XCTUnwrap(recorder.sample(Reading.decode(next),at:1,raw:next,source:decoder))
        XCTAssertNil(first.value.resistance)
        XCTAssertEqual(first.value.watts,44)
        XCTAssertEqual(try XCTUnwrap(first.value.distance),1000/(2.68*60),accuracy:1e-9)
        XCTAssertEqual(try XCTUnwrap(first.value.calories),0.06347390131282116,accuracy:1e-10)
        for second in 2...6 {
            let raw = decoder.reading(now:Int64(second)*1000)
            _ = recorder.sample(Reading.decode(raw),at:Double(second),raw:raw,source:decoder)
        }
        XCTAssertEqual(recorder.workout.calories,first.value.calories)
        XCTAssertEqual(recorder.workout.distance,first.value.distance)
        XCTAssertNil(recorder.recent.last?.value.cadence)
        recorder.pause(6)
        recorder.resume(18,raw:packet(106,18000))
        let resumed = packet(107,19000)
        _ = recorder.sample(Reading.decode(resumed),at:19,raw:resumed,source:decoder)
        XCTAssertEqual(try XCTUnwrap(recorder.workout.distance),2000/(2.68*60),accuracy:1e-9)
        XCTAssertEqual(try XCTUnwrap(recorder.workout.calories),0.12694780262564232,accuracy:1e-10)
        XCTAssertEqual(recorder.workout.elapsed,7000)
    }

    func testV1EnergyUsesOriginalUnroundedModelAndValidZero() throws {
        // power-intl-2.1.14.tsv, kind 2, subtype 17, 24 steps, 60 rpm,
        // level 12, weight 70. A different MET cannot change this source.
        for met in [1.0,20.0] {
            let decoder = AppleDecoder(name:"MB-EP",discovered:"ffe0")
            var vector = Data([0xab,4,0x11,11,17,0,9,0,0,1,0xf4,0,0,12,125])
            var w = Workout(device:"MB-EP",machine:"ELLIPTICAL",family:"V1",staged:false)
            w.met = met
            XCTAssertTrue(decoder.input(key:"ffe4",bytes:bytes(vector),now:0))
            var recorder = Recorder(w)
            recorder.resume(0,raw:decoder.reading(now:0))
            decoder.activeSecond()
            XCTAssertTrue(decoder.input(key:"ffe4",bytes:bytes(vector),now:1000))
            let raw = decoder.reading(now:1000)
            let p = try XCTUnwrap(recorder.sample(Reading.decode(raw),at:1,raw:raw,source:decoder))
            XCTAssertEqual(p.value.watts,235)
            XCTAssertTrue(p.value.estimated)
            XCTAssertEqual(try XCTUnwrap(p.value.calories),0.2552028575245512,accuracy:1e-10)
            XCTAssertEqual(try XCTUnwrap(p.value.distance),60/2.68/4/3.6,accuracy:1e-10)
            XCTAssertEqual(recorder.workout.energyModel,"legacy-v1")
            XCTAssertTrue(recorder.workout.estimatedDistance)
            vector[9] = 0
            vector[10] = 0
            XCTAssertTrue(decoder.input(key:"ffe4",bytes:bytes(vector),now:2000))
            let idle = decoder.reading(now:2000)
            let zero = try XCTUnwrap(recorder.sample(Reading.decode(idle),at:2,raw:idle,source:decoder))
            XCTAssertEqual(zero.value.cadence,0)
            XCTAssertEqual(zero.value.watts,0)
            XCTAssertEqual(zero.value.calories,p.value.calories)
            XCTAssertEqual(zero.value.distance,p.value.distance)
        }
    }

    func testRowingDeviceCountersResetAndPause() throws {
        // Android TelemetryTest.countersRebaseAcrossPauseResetAndReconnect
        var recorder = Recorder(Workout(device:"Row",machine:"ROWER",family:"FTMS",staged:false))
        recorder.resume(0,baseline:Reading(strokes:400,distance:900,calories:100))
        _ = recorder.sample(Reading(strokes:402,distance:920,calories:102),at:1)
        recorder.pause(1)
        XCTAssertNil(recorder.sample(Reading(strokes:406,distance:950,calories:105),at:2))
        recorder.resume(3,baseline:Reading(strokes:406,distance:950,calories:105))
        _ = recorder.sample(Reading(strokes:407,distance:960,calories:106),at:4)
        XCTAssertEqual(recorder.workout.distance,30)
        XCTAssertEqual(recorder.workout.calories,3)
        XCTAssertEqual(recorder.workout.strokes,3)
        _ = recorder.sample(Reading(strokes:0,distance:0,calories:0),at:5)
        _ = recorder.sample(Reading(strokes:1,distance:5,calories:1),at:6)
        _ = recorder.sample(nil,at:7)
        _ = recorder.sample(Reading(strokes:200,distance:500,calories:90),at:8)
        XCTAssertEqual(recorder.workout.strokes,4)
        XCTAssertEqual(recorder.workout.distance,35)
        XCTAssertEqual(recorder.workout.calories,4)
        XCTAssertFalse(recorder.workout.estimatedDistance)
        XCTAssertEqual(recorder.workout.estimatedCalories,false)
        XCTAssertEqual(recorder.workout.energyModel,"device")
    }

    func testSharedDecoderOnAppleRuntime() {
        let decoder = AppleDecoder(name:"MB-EP", discovered:"ffe0")
        let vector = Data([0xab,4,0x11,11,17,0,9,0,0,1,0xf4,0,0,3,125])
        XCTAssertFalse(decoder.supportsLevel)
        XCTAssertTrue(decoder.input(key:"ffe4",bytes:bytes(vector),now:100))
        XCTAssertTrue(decoder.supportsLevel)
        let reading = Reading.decode(decoder.reading(now:100))
        XCTAssertEqual(reading.cadence,60)
        XCTAssertEqual(reading.resistance,3)
        XCTAssertEqual(reading.heart,125)
        XCTAssertFalse(decoder.input(key:"ffe4",bytes:bytes(vector.prefix(7)),now:500))
        XCTAssertNil(decoder.freshLevel)
        XCTAssertNil(Reading.decode(decoder.reading(now:5100)).cadence)
        XCTAssertNil(Reading.decode(decoder.reading(now:10100)).heart)
        XCTAssertNil(decoder.levelCommand(level:25))
        let other = AppleDecoder(name:"MEH-01", discovered:"ffe0")
        _ = other.input(key:"ffe4",bytes:bytes(vector),now:100)
        XCTAssertNil(other.levelCommand(level:3))
    }
}
#endif
