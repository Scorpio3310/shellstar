import AppKit
import UserNotifications

/// macOS notifications about chats that wait for an answer. Only the app itself has one: a
/// notification belongs to an app bundle, and the checks and the helper modes run without one.
@MainActor
final class ChatNotifier: NSObject, UNUserNotificationCenterDelegate {
    /// Someone clicked the notification about this chat.
    var open: (OpenChat.ID) -> Void = { _ in }
    /// Someone chose a notification's button.
    var act: (NoticeAction) -> Void = { _ in }
    /// Someone clicked the notification about a new version of the app.
    var openUpdate: () -> Void = {}
    private let center: UNUserNotificationCenter
    private var asked = false
    private nonisolated static let key = "chat"
    private nonisolated static let updateKey = "update"

    /// Nil where macOS has no notifications to give: outside an app bundle.
    static func make() -> ChatNotifier? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return ChatNotifier()
    }
    private override init() {
        center = .current()
        super.init()
        center.delegate = self
        // A notification's buttons are a category's, registered with macOS before the first one is posted.
        center.setNotificationCategories(Set(NoticeAction.allCases.map { action in UNNotificationCategory(
            identifier: action.rawValue, actions: [UNNotificationAction(identifier: action.rawValue, title: action.title, options: [])],
            intentIdentifiers: [], options: []) }))
    }

    /// macOS asks the person once, the first time, and remembers the answer. The badge is asked for
    /// as well: once an app notifies, macOS shows a number on its Dock icon only with that leave.
    func ask() {
        guard !asked else { return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }
    /// Asks now, for Allow Notifications… in a window without a project, and says what macOS has answered. macOS shows its question only
    /// once; after that this changes nothing.
    func request() async -> PickerState.NotificationLeave {
        asked = true
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        return await leave()
    }
    /// What macOS lets the app do, for a window without a project.
    func leave() async -> PickerState.NotificationLeave {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }
    /// A request with the same name takes the place of the one before it, so a chat has one notification.
    func post(_ notice: ChatNotice) {
        let content = UNMutableNotificationContent()
        content.title = notice.project
        content.subtitle = notice.subtitle
        content.body = notice.body
        content.sound = notice.sound ? .default : nil
        content.userInfo = [ChatNotifier.key: notice.id.uuidString]
        if let action = notice.action { content.categoryIdentifier = action.rawValue }
        center.add(UNNotificationRequest(identifier: notice.id.uuidString, content: content, trigger: nil))
    }
    func withdraw(_ id: OpenChat.ID) {
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }
    /// Says that a new version is out, as macOS's own updates do: a notification that waits in Notification Center
    /// and opens the update window when it is clicked. It is not a reason to ask for leave to notify: where the
    /// person has not given it, the answer is false and the app shows its window instead.
    func announce(_ release: UpdateRelease) async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return false }
        let content = UNMutableNotificationContent()
        content.title = "\(appName) \(AppVersion.words(release.version)) is available"
        content.body = "See what is new, and install it."
        content.userInfo = [ChatNotifier.updateKey: release.version]
        do { try await center.add(UNNotificationRequest(identifier: ChatNotifier.updateKey, content: content, trigger: nil)) }
        catch { return false }
        return true
    }
    /// The chats end with the app, and what was said about them goes with it.
    func clear() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    // MARK: UNUserNotificationCenterDelegate. macOS calls these off the main actor.

    /// The app is in front and shows another chat, or a project: the notification still appears.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        if let action = NoticeAction(rawValue: response.actionIdentifier) {
            await MainActor.run { self.act(action) }
            return
        }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        if response.notification.request.content.userInfo[ChatNotifier.updateKey] is String {
            await MainActor.run { self.openUpdate() }
            return
        }
        guard let text = response.notification.request.content.userInfo[ChatNotifier.key] as? String,
              let id = UUID(uuidString: text) else { return }
        await MainActor.run { self.open(id) }
    }
}
