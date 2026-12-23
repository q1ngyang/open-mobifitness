import Foundation
import OpenProtocol

struct Reading: Codable, Equatable {
    var cadence: Double?
    var resistance: Double?
    var speed: Double?
    var heart: Int?
    var watts: Double?
    var estimated = false
    var strokes: Int?
    var incline: Double?
    var stepRate: Double?
    var distance: Double?
    var calories: Double?
    var stride: Double?
    var force: Double?
    var steps: Int?
    var targetCadence: Double?
    var jumps: Int?
    var continuousJumps: Int?
    var interruptions: Int?
    var repetitions: Int?
    var load: Double?
    var deviceSeconds: Int?
    var dumbbellFew: Int?
    var dumbbellNumber: Int?
    var distanceEstimated: Bool?
    var motionMs: Int?
    var moduli: [String:Double]?
}

struct Point: Codable, Identifiable {
    var id: Int
    var value: Reading
}

struct Workout: Identifiable, Codable {
    let id: UUID
    let start: Date
    let zone: String
    let device: String
    let machine: String
    let family: String
    let staged: Bool
    var owner: String?
    var startedUser: String?
    var startedName: String?
    var weight: Double?
    var met: Double?
    var weightSource: String?
    var metSource: String?
    var program: Program?
    var position: StageProgress?
    var status: String?
    var capabilities: String?
    var snapshot: String?
    var originalStart: String?
    var originalEnd: String?
    var archived: Bool?
    var ownerHistory: String?
    var extraCounts: [String:Int]?
    var peripheralID:UUID?
    var importedID: String?
    var importedDemo: Bool?
    var identityVersion: Int?
    var importedPlanID: String?
    var importedEnteredStages: String?
    var importedCompletedMs: Int?
    var workoutName: String?
    var energyModel: String?
    var estimatedCalories: Bool?
    var end: Date?
    var elapsed = 0
    var distance: Double?
    var estimatedDistance = false
    var calories: Double?
    var strokes: Int?
    var demo: Bool { importedDemo ?? (family == "DEMO") }
    var exchangeID: String { importedID ?? id.uuidString }
    var stage: Int? {
        if program != nil { return manualContinuation ? nil : position?.index }
        // Only a pre-library recording can have the legacy fixed interval flag.
        guard staged else { return nil }
        return elapsed < 120_000 ? 0 : elapsed < 480_000 ? 1 : elapsed < 600_000 ? 2 : 3
    }
    var target: Int? { program != nil ? nil : stage.flatMap { [50, 70, 45, nil][$0] } }
    init(device: String, machine: String, family: String, staged: Bool, id: UUID = UUID(), start: Date = Date(), zone: String = TimeZone.current.identifier) {
        self.id = id
        self.start = start
        self.zone = zone
        self.device = device.utf16.count <= 120 ? device : String(decoding:device.utf16.prefix(120),as:UTF16.self)
        self.machine = machine
        self.family = family
        self.staged = staged
    }
}

// Each window observes the same clock. A delayed callback records one point only.
struct Recorder {
    var workout: Workout
    private(set) var recent: [Point] = []
    private var anchor: TimeInterval?
    private var base = 0
    private var counters: Counters
    private var lastSecond = 0
    var running: Bool { anchor != nil }

    // Keep the existing 1 Hz timer near the start of each active second.
    // A timer left at its launch phase can fire at e.g. 29.888 s and
    // 31.152 s across a scene transition, then fire twice in second 31.
    // Leave a small margin after the boundary without changing sample times.
    var nextSampleDeadline: TimeInterval? {
        guard let anchor else { return nil }
        let nextSecond = (workout.elapsed / 1000 + 1) * 1000
        return anchor + Double(nextSecond - base) / 1000 + 0.05
    }

    init(_ workout: Workout, tail: [Point] = []) {
        self.workout = workout
        counters = Counters(workout,tail:tail.last?.value)
        recent = Array(tail.suffix(240))
        lastSecond = workout.elapsed / 1000
    }

    mutating func resume(_ now: TimeInterval, baseline: Reading? = nil, raw:Metrics? = nil) {
        guard !running, !workout.waitingForChoice else { return }
        anchor = now
        base = workout.elapsed
        counters.reset(baseline,raw:raw,at:workout.elapsed)
    }

    mutating func pause(_ now: TimeInterval) {
        updateTime(now)
        anchor = nil
        counters.reset()
        advanceStage()
    }

    private mutating func advanceStage() {
        if let program = workout.program {
            workout.position?.update(program,elapsed:workout.elapsed,distance:workout.distance,strokes:workout.strokes)
            if workout.waitingForChoice { anchor = nil; counters.reset() }
        }
    }

    private mutating func updateTime(_ now: TimeInterval) {
        guard let anchor else { return }
        var stamp = max(workout.elapsed, base + Int((now - anchor) * 1000))
        if let plan = workout.program, let deadline = workout.position?.deadline(plan) { stamp = min(stamp, deadline) }
        workout.elapsed = min(604_800_000, stamp)
    }

    mutating func sample(_ reading: Reading?, at now: TimeInterval, raw: Metrics? = nil, source: AppleDecoder? = nil) -> Point? {
        guard running else { return nil }
        updateTime(now)
        defer { advanceStage() }
        let second = workout.elapsed / 1000
        let terminal = workout.program.flatMap { workout.position?.deadline($0) } == workout.elapsed
        guard second > lastSecond || (terminal && workout.elapsed > (recent.last?.id ?? 0)) else { return nil }
        lastSecond = second
        guard var value = reading else { counters.reset(); return nil }
        let stamp = workout.elapsed
        counters.accumulate(&value,raw:raw,source:source,workout:&workout)
        let point = Point(id: stamp, value: value)
        recent.append(point)
        if recent.count > 240 { recent.removeFirst() }
        return point
    }
}

struct Feedback {
    enum Phase: String { case sending, awaiting, unconfirmed, matched, writeOnly, failed }
    let target: Double
    let readable: Bool
    var sentAt: TimeInterval?
    var failed = false
    var reading: Double?

    static func unconfirmedHint(machine:String) -> String {
        ["BIKE","ELLIPTICAL"].contains(machine) ? "control_pedal_hint" : "control_no_feedback"
    }

    func phase(at now: TimeInterval) -> Phase {
        if failed { return .failed }
        guard let sentAt else { return .sending }
        if !readable { return .writeOnly }
        if let reading, abs(reading-target) < 0.0001 { return .matched }
        return now - sentAt >= 5 ? .unconfirmed : .awaiting
    }

    func diagnostic(request:Int?,revision:Int,at now:TimeInterval) -> String {
        let id = request.map { String($0) } ?? "queued"
        let observed = readable ? (reading.map { String($0) } ?? "-") : "-"
        return "resistanceControl=\(id) target=\(target) phase=\(phase(at:now).rawValue) " +
            "expectsFeedback=\(readable) reading=\(observed) resistanceRevision=\(revision)"
    }
}
