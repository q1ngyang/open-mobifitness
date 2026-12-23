import Foundation

// One explicit connection request per role. Retry transport or discovery once,
// never a subscribed session, an initialization sequence or a control write.
struct ConnectionAttempt {
    enum Phase:Int64 {
        case searching = 10_000, connecting = 20_000, discovery = 15_000, setup = 60_000, retry = 1_000

        var labelKey:String {
            switch self {
            case .searching: return "ble_searching_device"
            case .connecting,.retry: return "connecting"
            case .discovery: return "ble_discovering"
            case .setup: return "ble_initializing"
            }
        }
    }
    enum Issue:String {
        case cancelled = "ble_connection_cancelled"
        case timedOut = "ble_connection_timeout"
        case subscriptions = "subscription_failed"
        case failed = "ble_connection_failed"
    }
    let id:UUID
    let name:String
    let started:Int64
    private(set) var phase:Phase = .searching
    private(set) var retried = false
    private(set) var ticket = UUID()
    var expires:Int64 { started + 90_000 }

    mutating func enter(_ next:Phase,at now:Int64) -> Int64 {
        phase = next
        ticket = UUID()
        return max(0,min(next.rawValue,expires-now))
    }
    mutating func recover(at now:Int64) -> Bool {
        guard !retried,phase == .connecting || phase == .discovery,
              now + Phase.retry.rawValue < expires else { return false }
        retried = true
        _ = enter(.retry,at:now)
        return true
    }
}
