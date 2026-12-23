#if DEBUG
import Foundation
#if targetEnvironment(simulator)
import OpenProtocol

// Exercise the real waiting path with an isolated simulator account. The
// ordinary demo always has its counters, including a valid zero at rest.
enum CounterFixture {
    case missing, delayed

    init?() {
        let process = ProcessInfo.processInfo
        guard let store = process.environment["OPENMOBI_TEST_STORE"], UUID(uuidString:store) != nil,
              process.arguments.contains("-demoFixture"), process.arguments.contains("-shortProgram") else { return nil }
        if process.arguments.contains("-missingCounters") { self = .missing }
        else if process.arguments.contains("-delayedCounters") { self = .delayed }
        else { return nil }
    }

    func filter(_ reading: inout Reading?, pending: PendingProgramStart?, now: TimeInterval) {
        if self == .delayed, let pending, now - pending.requestedAt >= 4 { return }
        reading?.distance = nil
    }
}

// Only the isolated simulator test store can opt in to a V2 packet stream.
// Keep the four user-facing demo options separate from these two read-only fixtures.
struct SmallEquipmentFixture {
    private let decoder = AppleDecoder(name:"MOBI-B",discovered:"8800")
    private let rope:Bool
    private let start:TimeInterval
    private(set) var machine:String

    init?(arguments:[String], now:TimeInterval) {
        guard UUID(uuidString:ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"] ?? "") != nil,
              arguments.contains("-fixtureRope") || arguments.contains("-fixtureDumbbell") else { return nil }
        rope = arguments.contains("-fixtureRope")
        start = now
        machine = rope ? "JUMP_ROPE" : "DUMBBELL"
        let stamp = Int64(now*1000)
        _ = decoder.input(key:"8802",bytes:bytes(Data([16,rope ? 1 : 2])),now:stamp)
        _ = decoder.input(key:"8801",bytes:bytes(Data([2])),now:stamp)
        guard decoder.equipment == machine, !decoder.allowsLevel else { return nil }
    }

    func packet(_ now:TimeInterval) -> Metrics? {
        let t = max(0,Int(now-start))
        let stamp = Int64(now*1000)
        func pair(_ n:Int) -> [UInt8] { [UInt8(truncatingIfNeeded:n >> 8),UInt8(truncatingIfNeeded:n)] }
        // Initial hardware counters deliberately differ from the session totals.
        var frame:[UInt8] = rope ? [0,0,120] : [4,3,0]
        frame += pair(60+t)
        frame += pair(rope ? 120+t*2 : 60+t)
        if rope {
            frame += pair(50+t)
            frame += [0,0]
            frame += pair(3+t/6)
            frame += pair(2*(t%6))
        } else {
            _ = decoder.input(key:"8812",bytes:bytes(Data([0,120])),now:stamp)
        }
        guard decoder.input(key:"8813",bytes:bytes(Data(frame)),now:stamp) else { return nil }
        return decoder.reading(now:stamp)
    }
}
#endif

struct DemoTelemetry {
    private var strokes = 0.0
    private var distance = 0.0
    private var stamp: TimeInterval?

    mutating func sample(machine:String, now:TimeInterval, workout:Workout?, moving:Bool, level:Int) -> Reading {
        let row = machine == "ROWER", treadmill = machine == "TREADMILL"
        var delta = max(0,now-(stamp ?? now))
        if let w = workout, let plan = w.program, let deadline = w.position?.deadline(plan) {
            delta = min(delta,Double(max(0,deadline-w.elapsed))/1000)
        }
        stamp = now
        let ms = workout.map { Double($0.elapsed) } ?? now*1000
        let cadence = moving ? (row ? 24.0 : 62.0) + sin(ms/7000)*6 : 0
        if moving {
            distance += 2*delta
            strokes += cadence*delta/60
        }
        return Reading(cadence:cadence,resistance:Double(level),speed:moving ? 2 : 0,
                       heart:moving ? 115+Int(cadence/10) : nil,watts:moving ? 60+Double(level)*3 : 0,
                       strokes:row ? Int(strokes) : nil,incline:treadmill ? 2 : nil,
                       stepRate:treadmill ? cadence*2 : nil,distance:distance,
                       stride:treadmill ? 0.72 : nil,force:row ? 180 : nil)
    }
    mutating func align(_ now:TimeInterval) { stamp = now }
}
#endif
