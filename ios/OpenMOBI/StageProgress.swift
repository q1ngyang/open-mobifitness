import Foundation

// Timed boundaries carry their exact deadline through a delayed tick. Distance
// and stroke boundaries can only move forward on an observed session counter.
struct StageProgress: Codable, Equatable {
    var index = 0
    var startTime = 0
    var distance: Double?
    var strokes: Int?
    var finished: Int?
    var pending = false

    func deadline(_ program:Program) -> Int? {
        guard finished == nil else { return nil }
        var deadline = startTime
        for stage in program.stages.dropFirst(index) {
            guard stage.condition == "TIME" else { return nil }
            deadline += Int(stage.target * 1000)
        }
        return deadline
    }
    func amount(_ step:Stage,elapsed:Int,distance:Double?,strokes:Int?) -> Double {
        switch step.condition {
        case "DISTANCE":
            guard let distance, let baseline = self.distance else { return 0 }
            return max(0,distance-baseline)
        case "STROKES":
            guard let strokes, let baseline = self.strokes else { return 0 }
            return Double(max(0,strokes-baseline))
        default: return Double(max(0,elapsed-startTime)) / 1000
        }
    }
    mutating func update(_ program:Program,elapsed:Int,distance:Double?,strokes:Int?) {
        if self.distance == nil { self.distance = distance }
        if self.strokes == nil { self.strokes = strokes }
        while finished == nil && program.stages.indices.contains(index) {
            let stage = program.stages[index]
            let reached = stage.condition == "TIME" ? elapsed >= startTime + Int(stage.target * 1000) :
                amount(stage,elapsed:elapsed,distance:distance,strokes:strokes) >= stage.target
            guard reached else { return }
            if index == program.stages.count-1 {
                finished = elapsed
                pending = true
            } else {
                index += 1
                startTime = stage.condition == "TIME" ? startTime + Int(stage.target * 1000) : elapsed
                self.distance = distance
                self.strokes = strokes
            }
        }
    }
}

extension Workout {
    var currentStage: Stage? {
        guard let program, let position, program.stages.indices.contains(position.index) else { return nil }
        return program.stages[position.index]
    }
    var waitingForChoice: Bool { position?.pending == true }
    var manualContinuation: Bool { position?.finished != nil && !waitingForChoice }
    func displaysPlanTarget(automatic:Bool) -> Bool {
        !manualContinuation && (automatic || machine == "ROWER" || machine == "TREADMILL")
    }
    var progress: Double {
        guard let step = currentStage, let position else { return 0 }
        if position.finished != nil { return 1 }
        return min(1, position.amount(step,elapsed:elapsed,distance:distance,strokes:strokes) / step.target)
    }
    var stageProgressPercent: Int? {
        guard let step = currentStage, step.condition != "TIME", position?.finished == nil else { return nil }
        return Int(progress * 100)
    }
    // Round a partial second up, as on Android. Keep the clock format for
    // the detailed stage view, and use localized units on live instruments.
    private var remainingSeconds: Int? {
        guard let step = currentStage, step.condition == "TIME" else { return nil }
        return Int(ceil(max(0,(1-progress)*step.target)-0.000001))
    }
    var liveRemaining: String {
        guard let seconds = remainingSeconds else { return remaining }
        return label("minutes_seconds",seconds/60,seconds%60)
    }
    var remaining: String {
        guard let step = currentStage else { return "—" }
        if let seconds = remainingSeconds { return elapsedText(seconds*1000) }
        let amount = max(0,(1-progress)*step.target)
        return number(amount) + " " + (step.condition == "STROKES" ? label("strokes") : "m")
    }
    var enteredStages: String {
        guard let position, let program else { return "" }
        return program.stages.prefix(position.index+1).map(\.id).joined(separator:";")
    }
}
private func elapsedText(_ value:Int) -> String { elapsed(value) }

struct RangeMonitor {
    enum Position: String { case unavailable, below = "hint_below", within = "hint_within", above = "hint_above" }
    private(set) var position = Position.unavailable
    private var since: TimeInterval = 0
    private var alerted: TimeInterval?
    mutating func sample(_ value:Double?,at now:TimeInterval,bounds:Bounds) -> Bool {
        guard let value, value.isFinite, bounds.enabled else { self = RangeMonitor(); return false }
        let margin = min(2,((bounds.upper ?? .infinity) - (bounds.lower ?? 0))/2)
        let next: Position
        if let lower = bounds.lower, value < lower || position == .below && value < lower+margin { next = .below }
        else if let upper = bounds.upper, value > upper || position == .above && value > upper-(bounds.lower == nil ? 2 : margin) { next = .above }
        else { next = .within }
        if position != next { position = next; since = now }
        if next != .within && now-since >= 5 && now-(alerted ?? -.infinity) >= 30 {
            alerted = now
            return true
        }
        return false
    }
}

struct StageController {
    private struct Attempt: Equatable {
        let index: Int
        let target: Double
        let revision: Int
    }
    private var previous: Attempt?
    private var sent = -TimeInterval.infinity

    mutating func step(stage:Int, goal:Double, actual:Double?, revision:Int, feedback:Feedback?, now:TimeInterval, scale:ResistanceScale = .demo) -> Double? {
        // An authorized write-only link has no setpoint before its first write.
        // The starting tick is for control arithmetic only, never a reading.
        let base = actual ?? scale.minimum
        guard scale.contains(base),scale.contains(goal),abs(base-goal) > 0.0001,now-sent >= 2,
              let target = scale.next(base,goal > base ? 1 : -1) else { return nil }
        if let phase = feedback?.phase(at:now), phase == .sending || phase == .awaiting { return nil }
        let next = Attempt(index:stage,target:target,revision:revision)
        guard next != previous else { return nil }
        previous = next
        sent = now
        return target
    }
}

struct WorkoutHints {
    var muted = false
    private(set) var frequency = RangeMonitor()
    private(set) var heart = RangeMonitor()
    private var last: TimeInterval?
    private var stage: String?

    mutating func reset() {
        frequency = RangeMonitor()
        heart = RangeMonitor()
        stage = nil
    }

    mutating func sample(_ w:Workout, value:Reading?, at now:TimeInterval) -> Bool {
        guard let plan = w.program, let step = w.currentStage, w.position?.finished == nil else { reset(); return false }
        if step.id != stage { reset(); stage = step.id }
        let rate = w.machine == "TREADMILL" ? value?.stepRate : value?.cadence
        let f = frequency.sample(rate,at:now,bounds:step.frequency.resolved(plan.frequency))
        let h = heart.sample(value?.heart.flatMap { $0 > 0 ? Double($0) : nil },at:now,bounds:step.heart.resolved(plan.heart))
        guard !muted, f || h, now-(last ?? -.infinity) >= 30 else { return false }
        last = now
        return true
    }
}
