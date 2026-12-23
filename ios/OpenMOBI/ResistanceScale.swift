import Foundation

// One index per attainable setting. The reported upper bound is not always
// exactly on a step. Keep wire values separate from the slider's integer index.
struct ResistanceScale:Equatable {
    let minimum:Double
    let maximum:Double
    let increment:Double
    let steps:Int
    static let demo = ResistanceScale(minimum:1,maximum:24,increment:1)!

    init?(minimum:Double,maximum:Double,increment:Double) {
        guard minimum >= 0,maximum > minimum,maximum <= 3276.7,increment.isFinite,increment > 0,
              let steps = Int(exactly:floor((maximum-minimum)/increment+0.000001)),steps > 0 else { return nil }
        self.minimum = minimum
        self.maximum = maximum
        self.increment = increment
        self.steps = steps
    }
    func index(_ level:Double) -> Int {
        guard level.isFinite else { return 0 }
        let clamped = min(max(level,minimum),maximum)
        return min(steps,Int(((clamped-minimum)/increment).rounded()))
    }
    func value(at index:Int) -> Double {
        let value = minimum + Double(min(max(0,index),steps))*increment
        return (value*1_000_000).rounded()/1_000_000
    }
    func contains(_ level:Double) -> Bool {
        level.isFinite && abs(value(at:index(level))-level) < 0.0001
    }
    func target(_ percent:Int) -> Double {
        value(at:index(maximum*Double(min(100,max(0,percent)))/100))
    }
    func percent(_ value:Double) -> Int {
        Int((max(0,min(maximum,value))/maximum*100).rounded())
    }
    func next(_ value:Double,_ direction:Int) -> Double? {
        guard abs(direction) == 1,contains(value) else { return nil }
        let next = index(value)+direction
        return (0...steps).contains(next) ? self.value(at:next) : nil
    }
}

// A manual change replaces the previous *unsent* value, including an identical
// target. The deadline belongs to the last dispatched write, not to the tap.
struct ManualLevels {
    static let gap:Int64 = 700
    struct Scope:Equatable {
        let connection:UUID
        let session:UUID
        let window:UUID
        let scale:ResistanceScale
        let readable:Bool
    }
    struct Request {
        let id = UUID()
        let scope:Scope
        let target:Double
        let due:Int64
        var feedback:Feedback { Feedback(target:target,readable:scope.readable) }
    }
    private(set) var pending:Request?

    mutating func replace(_ target:Double,scope:Scope,due:Int64) -> UUID {
        let request = Request(scope:scope,target:target,due:due)
        pending = request
        return request.id
    }
    mutating func cancel() { pending = nil }

    mutating func take(_ id:UUID,scope:Scope?,now:Int64) -> Double? {
        guard let request = pending, request.id == id else { return nil }
        pending = nil
        // Never replay a stale release after suspension or a change of owner.
        guard request.scope == scope, now >= request.due, now-request.due < Self.gap,
              request.scope.scale.contains(request.target) else { return nil }
        return request.target
    }
}

// The HuanTong control point consumes the current setpoint once per second.
// Anchor deadlines to dispatch, never to the time a GATT callback arrived.
struct HuanTongSchedule {
    private(set) var due:Int64?
    private(set) var interrupted = false
    private var failing = false

    mutating func start(at now:Int64) { due = now + 1000 }
    mutating func tick(at now:Int64,available:Bool) -> Bool {
        guard let deadline = due, now >= deadline else { return false }
        let late = now - deadline
        // Skip missed periods. Never follow a delayed write with a burst.
        due = (late > 300 ? now : deadline) + 1000
        if !available || late >= 1000 { result(false) }
        return available
    }
    mutating func result(_ ok:Bool) {
        if !ok && !failing { interrupted = true }
        failing = !ok
    }
    mutating func acknowledge() { interrupted = false }
}

// With generic FTMS a GATT write acknowledgement and the matching indication
// can arrive in either order. Neither is a measurement.
struct WriteReceipt {
    let opcode:UInt8?
    private(set) var acknowledged:Bool?
    private(set) var indicated:Bool?
    mutating func acknowledge(_ ok:Bool) {
        guard acknowledged == nil else { return }
        acknowledged = ok
    }
    mutating func receive(_ data:Data) {
        guard let opcode,indicated == nil,data.count >= 3,data.first == 0x80,data[data.startIndex+1] == opcode else { return }
        indicated = data[data.startIndex+2] == 1
    }
    var result:Bool? {
        guard let acknowledged else { return nil }
        if !acknowledged { return false }
        return opcode == nil ? true : indicated
    }
}
