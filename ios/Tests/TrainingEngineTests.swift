import XCTest
@testable import OpenMOBI

final class TrainingEngineTests:XCTestCase {
    func testRequiredCountersBeforeRecording() {
        let link = UUID()
        var plan = Program(title:"Mixed",machine:"ROWER",stages:[Stage(target:60)])
        XCTAssertTrue(PendingProgramStart.hasCounters(for:plan,in:nil))
        plan.stages.append(Stage(condition:"DISTANCE",target:500))
        XCTAssertFalse(PendingProgramStart.hasCounters(for:plan,in:Reading(speed:2)))
        XCTAssertTrue(PendingProgramStart.hasCounters(for:plan,in:Reading(distance:0)))
        plan.stages.append(Stage(condition:"STROKES",target:24))
        let request = PendingProgramStart(program:plan,userID:"A",connectionID:link,requestedAt:10)
        let both = Reading(strokes:0,distance:0)
        func check(_ time: TimeInterval, _ reading: Reading?, user: String = "A",
                   machine: String = "ROWER", connection: UUID? = link) -> PendingProgramStart.Decision {
            request.decision(at:time,user:user,machine:machine,connection:connection,reading:reading)
        }
        XCTAssertEqual(check(10,nil),.wait)
        XCTAssertEqual(check(11,Reading(strokes:1)),.wait)
        XCTAssertEqual(check(12,Reading(distance:15)),.wait)
        XCTAssertEqual(check(13,both,connection:nil),.invalidated)
        XCTAssertEqual(check(14,both,connection:UUID()),.invalidated)
        XCTAssertEqual(check(15,both,user:"B"),.invalidated)
        XCTAssertEqual(check(16,both,machine:"BIKE"),.invalidated)
        XCTAssertEqual(check(17.999,both),.start)
        XCTAssertEqual(check(18,both),.expired)
        XCTAssertEqual(check(19,nil),.expired)
    }

    func testTimedAndCounterStagesAndContinuation() throws {
        var w = Workout(device:"Row",machine:"ROWER",family:"DEMO",staged:true)
        w.program = Program(title:"Mixed",machine:"ROWER",stages:[
            Stage(target:2), Stage(condition:"DISTANCE",target:4),
            Stage(condition:"STROKES",target:2), Stage(target:1)])
        w.position = StageProgress(distance:0,strokes:0)
        var r = Recorder(w)
        func frame(_ i:Int) -> Reading { Reading(strokes:10+i,distance:500+Double(2*i)) }
        r.resume(0,baseline:frame(0))
        for i in 1...6 {
            XCTAssertNotNil(r.sample(frame(i),at:Double(i)))
            XCTAssertEqual(r.workout.stage,i/2)
            XCTAssertEqual(r.workout.stageProgressPercent,[nil,0,50,0,50,nil][i-1])
        }
        XCTAssertNotNil(r.sample(frame(7),at:8.5))
        XCTAssertEqual(r.workout.position?.finished,7000)
        XCTAssertEqual(r.workout.elapsed,7000)
        XCTAssertFalse(r.running)
        r.resume(10)
        XCTAssertNil(r.sample(frame(20),at:20))
        XCTAssertEqual(r.workout.elapsed,7000)
        let persisted = try JSONDecoder().decode(Workout.self, from:JSONEncoder().encode(r.workout))
        var restored = Recorder(persisted,tail:r.recent)
        XCTAssertTrue(restored.workout.waitingForChoice)
        restored.workout.position?.pending = false
        restored.resume(90,baseline:frame(90))
        XCTAssertNotNil(restored.sample(frame(91),at:91))
        XCTAssertEqual(restored.workout.id,w.id)
        XCTAssertEqual(restored.workout.position?.finished,7000)
        XCTAssertEqual(restored.workout.elapsed,8000)
        XCTAssertEqual(restored.workout.distance,16)
        XCTAssertEqual(restored.workout.strokes,8)
        XCTAssertTrue(restored.workout.manualContinuation)
    }

    func testEnergyAndSuspension() {
        var w = Workout(device:"Demo",machine:"BIKE",family:"DEMO",staged:false)
        w.weight = 80
        w.met = 6
        var r = Recorder(w)
        let moving = Reading(speed:2)
        r.resume(0,baseline:moving)
        _ = r.sample(moving,at:1)
        _ = r.sample(moving,at:12)
        XCTAssertTrue(r.workout.estimatedDistance)
        XCTAssertEqual(r.workout.estimatedCalories,true)
        XCTAssertEqual(r.workout.energyModel,"met")
        XCTAssertEqual(r.workout.distance,2)
        XCTAssertEqual(r.workout.calories ?? 0,0.14,accuracy:0.00001)
        _ = r.sample(Reading(speed:0,calories:75),at:13)
        XCTAssertEqual(r.workout.energyModel,"mixed")
        XCTAssertEqual(r.workout.calories ?? 0,0.14,accuracy:0.00001)
    }

    func testAutomaticRequiresFreshFeedbackOrStage() {
        var c = StageController()
        let f = Feedback(target:4,readable:true,sentAt:10)
        XCTAssertEqual(c.step(stage:0,goal:8,actual:3,revision:2,feedback:nil,now:10),4)
        XCTAssertNil(c.step(stage:0,goal:8,actual:3,revision:3,feedback:f,now:12))
        XCTAssertNil(c.step(stage:0,goal:8,actual:3,revision:2,feedback:f,now:17))
        XCTAssertEqual(c.step(stage:0,goal:8,actual:3,revision:3,feedback:f,now:18),4)
        XCTAssertNil(c.step(stage:0,goal:8,actual:4,revision:4,feedback:nil,now:19))
        XCTAssertEqual(c.step(stage:1,goal:1,actual:4,revision:4,feedback:nil,now:20),3)
    }

    func testHintsHysteresisResetAndGlobalThrottle() {
        var hints = WorkoutHints()
        var w = Workout(device:"Demo",machine:"BIKE",family:"DEMO",staged:true)
        w.program = Program(title:"Monitor",machine:"BIKE",frequency:Bounds(mode:"CUSTOM",lower:55),
                            heart:Bounds(mode:"CUSTOM",upper:140))
        w.position = StageProgress()
        let low = Reading(cadence:40,heart:110)
        XCTAssertFalse(hints.sample(w,value:low,at:0))
        XCTAssertFalse(hints.sample(w,value:low,at:4))
        XCTAssertTrue(hints.sample(w,value:low,at:5))
        XCTAssertFalse(hints.sample(w,value:Reading(cadence:56),at:6))
        XCTAssertEqual(hints.frequency.position,.below)
        XCTAssertFalse(hints.sample(w,value:Reading(cadence:57,heart:152),at:7))
        XCTAssertEqual(hints.frequency.position,.within)
        XCTAssertFalse(hints.sample(w,value:Reading(heart:152),at:12))
        XCTAssertFalse(hints.sample(w,value:nil,at:35))
        XCTAssertFalse(hints.sample(w,value:low,at:37))
        XCTAssertTrue(hints.sample(w,value:low,at:42))
        hints.reset()
        XCTAssertEqual(hints.frequency.position,.unavailable)
    }
}

final class TransportTests:XCTestCase {
    func testManualLevelReplacementsUseLastWriteAndExpireWithScope() {
        let connection = UUID(), session = UUID(), owner = UUID()
        let scope = ManualLevels.Scope(connection:connection,session:session,window:owner,scale:.demo,readable:true)
        var queue = ManualLevels()
        XCTAssertEqual(ManualLevels.gap,700)
        let first = queue.replace(6,scope:scope,due:700)
        let replacement = queue.replace(7,scope:scope,due:700)
        let latest = queue.replace(7,scope:scope,due:700)
        XCTAssertNil(queue.take(first,scope:scope,now:700))
        XCTAssertNil(queue.take(replacement,scope:scope,now:700))
        XCTAssertEqual(queue.pending?.feedback.phase(at:1),.sending)
        XCTAssertNil(queue.pending?.feedback.reading)
        XCTAssertEqual(queue.take(latest,scope:scope,now:700),7)
        XCTAssertNil(queue.take(latest,scope:scope,now:701))
        XCTAssertNil(queue.pending)

        let exited = queue.replace(9,scope:scope,due:7400)
        queue.cancel()
        XCTAssertNil(queue.take(exited,scope:scope,now:7400))
        for other:ManualLevels.Scope? in [
            nil, .init(connection:UUID(),session:session,window:owner,scale:.demo,readable:true),
            .init(connection:connection,session:UUID(),window:owner,scale:.demo,readable:true),
            .init(connection:connection,session:session,window:UUID(),scale:.demo,readable:true),
            .init(connection:connection,session:session,window:owner,scale:.demo,readable:false)
        ] {
            let old = queue.replace(7,scope:scope,due:8000)
            XCTAssertNil(queue.take(old,scope:other,now:8001))
            XCTAssertNil(queue.take(old,scope:scope,now:8002))
        }
        for now:Int64 in [7999,8700,18_000] {
            let id = queue.replace(7,scope:scope,due:8000)
            XCTAssertNil(queue.take(id,scope:scope,now:now))
        }
        let invalid = queue.replace(25,scope:scope,due:9000)
        XCTAssertNil(queue.take(invalid,scope:scope,now:9000))
    }

    func testScaleTicksAndOffStepEnd() throws {
        let s = try XCTUnwrap(ResistanceScale(minimum:0,maximum:25.5,increment:0.5))
        XCTAssertEqual(s.target(0),0)
        XCTAssertEqual(s.target(50),13)
        XCTAssertEqual(s.next(0,1),0.5)
        XCTAssertNil(s.next(0,-1))
        XCTAssertEqual(PresetEdit.parse("0, 1.5, 25.5",scale:s),[0,1.5,25.5])
        XCTAssertNil(PresetEdit.parse("1.1",scale:s))
        let uneven = try XCTUnwrap(ResistanceScale(minimum:0.5,maximum:9,increment:1))
        XCTAssertEqual(uneven.target(100),8.5)
        XCTAssertFalse(uneven.contains(9))
        var controller = StageController()
        XCTAssertEqual(controller.step(stage:0,goal:5.5,actual:0,revision:1,feedback:nil,now:1,scale:s),0.5)
        XCTAssertNil(controller.step(stage:0,goal:5.5,actual:0,revision:1,feedback:nil,now:5,scale:s))
        var feedback = Feedback(target:0.5,readable:true,sentAt:1)
        XCTAssertEqual(feedback.phase(at:7),.unconfirmed)
        feedback.reading = 0.5
        XCTAssertEqual(feedback.phase(at:9),.matched)
        feedback.failed = true
        XCTAssertEqual(feedback.phase(at:10),.failed)
    }

    func testIndicationAndTransportOrdering() {
        for transportFirst in [true,false] {
            var ack = WriteReceipt(opcode:4)
            if transportFirst { ack.acknowledge(true) }
            ack.receive(Data([0x80,0,1]))
            ack.receive(Data([0x80,4]))
            XCTAssertNil(ack.result)
            ack.receive(Data([0x80,4,1]))
            if !transportFirst { XCTAssertNil(ack.result); ack.acknowledge(true) }
            XCTAssertEqual(ack.result,true)
        }
        var failed = WriteReceipt(opcode:0)
        failed.receive(Data([0x80,0,1]))
        failed.acknowledge(false)
        XCTAssertEqual(failed.result,false)
        var denied = WriteReceipt(opcode:4)
        denied.acknowledge(true)
        denied.receive(Data([0x80,4,5]))
        XCTAssertEqual(denied.result,false)
    }
}

extension TrainingEngineTests {
    func testHintModesMissingPulseCooldownAndReset() {
        var w = Workout(device:"Demo",machine:"TREADMILL",family:"DEMO",staged:true)
        var custom = Stage()
        custom.frequency = Bounds(mode:"CUSTOM",lower:95,upper:97)
        custom.heart = Bounds(mode:"OFF")
        var disabled = Stage()
        disabled.frequency = Bounds(mode:"OFF")
        w.program = Program(title:"Checks",machine:"TREADMILL",stages:[custom,disabled,Stage()],
                            frequency:Bounds(mode:"CUSTOM",lower:50),heart:Bounds(mode:"CUSTOM",lower:100))
        w.position = StageProgress()
        var hints = WorkoutHints()
        let low = Reading(cadence:45,heart:92,stepRate:94)
        XCTAssertFalse(hints.sample(w,value:low,at:0))
        XCTAssertTrue(hints.sample(w,value:low,at:5))
        XCTAssertEqual(hints.heart.position,.unavailable)
        XCTAssertFalse(hints.sample(w,value:Reading(stepRate:96),at:6))
        XCTAssertEqual(hints.frequency.position,.within)
        w.position?.index = 1
        XCTAssertFalse(hints.sample(w,value:low,at:7))
        XCTAssertEqual(hints.frequency.position,.unavailable)
        XCTAssertEqual(hints.heart.position,.below)
        XCTAssertFalse(hints.sample(w,value:low,at:12))
        XCTAssertFalse(hints.sample(w,value:Reading(heart:0),at:16))
        XCTAssertEqual(hints.heart.position,.unavailable)
        hints.muted = true
        XCTAssertFalse(hints.sample(w,value:low,at:30))
        XCTAssertFalse(hints.sample(w,value:low,at:35))
        hints.reset()
        XCTAssertTrue(hints.muted)
        hints.muted = false
        w.position?.index = 2
        XCTAssertFalse(hints.sample(w,value:low,at:37))
        XCTAssertEqual(hints.frequency.position,.within)
        XCTAssertTrue(hints.sample(w,value:low,at:42))
        XCTAssertFalse(hints.sample(w,value:low,at:71))
        XCTAssertTrue(hints.sample(w,value:low,at:72))
        XCTAssertFalse(hints.sample(w,value:nil,at:74))
        XCTAssertEqual(hints.frequency.position,.unavailable)
        XCTAssertEqual(hints.heart.position,.unavailable)
    }
}
