import OpenProtocol

extension AppleTelemetry {
    func packet(_ r: Reading) -> Metrics {
        func real(_ n:Double?) -> KotlinDouble? { n.map { KotlinDouble(double:$0) } }
        func count(_ n:Int?) -> KotlinInt? { n.flatMap(Int32.init(exactly:)).map { KotlinInt(int:$0) } }
        return counters(cadence:real(r.cadence), speed:real(r.speed), power:real(r.watts), estimated:r.estimated,
                        rate:real(r.stepRate),distance:real(r.distance),virtual:r.distanceEstimated == true,
                        calories:real(r.calories),strokes:count(r.strokes),steps:count(r.steps),jumps:count(r.jumps),
                        reps:count(r.repetitions),breaks:count(r.interruptions))
    }
}

// The calculator is transient. The committed header + last point contain
// everything needed to restore it after a failed transaction or relaunch.
struct Counters {
    private let totals: AppleTelemetry
    private var last: Int?

    init(_ w: Workout, tail: Reading?) {
        totals = AppleTelemetry(equipment:w.machine,family:w.family,kg:w.weight ?? 70,met:w.met ?? 5)
        var r = tail ?? Reading()
        r.distance = w.distance
        r.strokes = w.strokes ?? r.strokes
        r.calories = w.calories
        totals.restore(last:totals.packet(r),distanceEstimated:w.estimatedDistance,
                       caloriesEstimated:w.estimatedCalories == true,model:w.energyModel ?? "")
    }

    mutating func reset(_ value:Reading? = nil, raw:Metrics? = nil, at stamp:Int = 0) {
        totals.rebase()
        last = nil
        // Preserve the device's cumulative motion clock and reset counter.
        // A display Reading alone cannot seed the first active AT-R interval.
        if let packet = raw ?? value.map({ totals.packet($0) }) {
            _ = totals.observe(raw:packet,ms:0,active:false,source:nil)
            last = stamp
        }
    }

    mutating func accumulate(_ r:inout Reading, raw:Metrics?, source:AppleDecoder?, workout w:inout Workout) {
        var delta = w.elapsed - (last ?? w.elapsed)
        if !(0...5000).contains(delta) { totals.rebase(); delta = 0 }
        let m = totals.observe(raw:raw ?? totals.packet(r),ms:Int64(delta),active:true,source:source)
        last = w.elapsed
        r.distance = m.distanceM?.doubleValue
        r.strokes = m.strokes?.intValue
        r.calories = m.caloriesKcal?.doubleValue
        r.steps = m.stepCount?.intValue
        r.jumps = m.jumpCount?.intValue
        r.repetitions = m.repetitions?.intValue
        r.interruptions = m.jumpInterruptions?.intValue
        r.distanceEstimated = m.distanceEstimated
        r.motionMs = nil
        w.distance = r.distance
        w.strokes = r.strokes
        w.calories = r.calories
        w.estimatedDistance = totals.distanceEstimated
        w.estimatedCalories = totals.caloriesEstimated
        w.energyModel = totals.energyModel
    }
}
