import SwiftUI
import UserNotifications

// A notification is a point-in-time status and a route. Its payload cannot
// pause, resume or reconnect and contains no name, peripheral ID or reading.
struct TrainingNotice:Equatable {
    let session:UUID?
    let key:String
    let detail:String
    let demo:Bool

    init(session:UUID?,running:Bool,connected:Bool,completed:Bool,elapsedMs:Int?,demo:Bool,interrupted:Bool = false) {
        self.session = session
        self.demo = demo
        if interrupted && connected { key = "setpointInterrupted" }
        else if session == nil { key = connected ? "notification_ready" : "notification_connecting" }
        else if !connected { key = "notification_disconnected" }
        else if completed { key = "plan_finished" }
        else if elapsedMs == nil { key = "control_only" }
        else { key = running ? "notification_active" : "notification_paused" }
        if let elapsedMs, !running { detail = elapsed(elapsedMs) }
        else if session != nil && elapsedMs == nil { detail = label("not_recording") }
        else { detail = "" }
    }
    func content() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.interruptionLevel = .passive
        content.title = (demo ? loc("demoShort")+" · " : "")+label(key)
        content.body = [detail,label(session == nil ? "devices" : "return_workout")].filter { !$0.isEmpty }.joined(separator:" · ")
        if let session { content.userInfo = ["workout":session.uuidString] }
        return content
    }
    static func current(_ info:[AnyHashable:Any],active:UUID?) -> UUID? {
        guard let active,let raw = info["workout"] as? String,UUID(uuidString:raw) == active else { return nil }
        return active
    }
}

@MainActor final class TrainingNotifications:NSObject, ObservableObject, @preconcurrency UNUserNotificationCenterDelegate {
    private static let identifier = "org.openmobifitness.status"
    private let center = UNUserNotificationCenter.current()
    @Published private(set) var permission:UNAuthorizationStatus = .notDetermined
    @Published private(set) var failed = false
    private var asked = false
    private var scheduled:TrainingNotice?
    private var worker:Task<Void,Never>?
    private var revision = 0
    var open:(([AnyHashable:Any]) -> Void)?

    func setup() {
        center.delegate = self
        clear()
        refresh()
    }
    func refresh() {
        Task { permission = await center.notificationSettings().authorizationStatus }
    }
    func request() {
        guard !asked,permission == .notDetermined else { return }
        asked = true
        Task {
            defer { asked = false }
            do {
                if await center.notificationSettings().authorizationStatus == .notDetermined {
                    _ = try await center.requestAuthorization(options:[.alert])
                }
                failed = false
            } catch { failed = true }
            permission = await center.notificationSettings().authorizationStatus
        }
    }
    private func clear() {
        center.removePendingNotificationRequests(withIdentifiers:[Self.identifier])
        center.removeDeliveredNotifications(withIdentifiers:[Self.identifier])
    }
    func show(_ notice:TrainingNotice?) {
        guard scheduled != notice else { return }
        scheduled = notice
        revision += 1
        let ticket = revision
        let previous = worker
        previous?.cancel()
        worker = Task { [weak self] in
            await previous?.value
            guard let self, ticket == revision else { return }
            clear()
            guard let notice else { return }
            let status = await center.notificationSettings().authorizationStatus
            guard ticket == revision, [.authorized,.ephemeral,.provisional].contains(status) else { return }
            do {
                try await center.add(UNNotificationRequest(identifier:Self.identifier,content:notice.content(),trigger:nil))
                failed = false
            } catch { failed = true }
        }
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse) async {
        let request = response.notification.request
        guard request.identifier == Self.identifier,response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        open?(request.content.userInfo)
    }
}

struct NotificationsSetting:View {
    @ObservedObject var notifications:TrainingNotifications
    @Environment(\.openURL) private var openURL
    var body:some View {
        Section {
            Button {
                if notifications.permission == .notDetermined { notifications.request() }
                else if let url = URL(string:UIApplication.openNotificationSettingsURLString) { openURL(url) }
            } label: {
                LabeledContent {
                    switch notifications.permission {
                    case .notDetermined: Text("noticeAsk")
                    case .denied: Text("noticeOff")
                    default: Text("noticeOn")
                    }
                } label: { Label("noticeHeading",systemImage:"bell") }
            }.accessibilityIdentifier("setting-notices")
            if notifications.failed { Text("noticeFailure").foregroundStyle(.secondary) }
        } footer: { Text("noticeInfo") }
        .onAppear { notifications.refresh() }
    }
}
