import SwiftUI
import UserNotifications
import BackgroundTasks

/// iPhone notifications. While the app is open the 10-second banner inside the app is used instead.
/// In the background iOS wakes the app from time to time (it decides when, usually not more often than every 15 minutes) and new activities
/// are announced then. Instant delivery needs Apple push (paid developer account), which this build does not have.
@MainActor
final class GoNotifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = GoNotifier()
    nonisolated static let taskId = "ai.stockvision.app.refresh"
    private static let seenKey = "announcedActivities"
    private static let testId = "test"
    @Published private(set) var status: UNAuthorizationStatus = .notDetermined
    /// Set when the person taps a notification.
    @Published var openActivityId: String?

    var isAllowed: Bool { status == .authorized || status == .provisional }

    func start() { UNUserNotificationCenter.current().delegate = self }

    func refreshStatus() async { status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }

    /// Shows the iPhone's own question. iOS asks only once; after "Don't Allow" only the iPhone settings can change it.
    func ask() async {
        await refreshStatus()
        guard status == .notDetermined else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refreshStatus()
    }

    func sendTest() { post(id: Self.testId, title: "Gastro Smart", body: tr("Notifications work on this iPhone."), sound: true) }

    private func post(id: String, title: String, body: String, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body
        if sound { content.sound = .default }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// Notifications of the web version on the Home Screen come in the language that was chosen last, also when it was chosen here.
    static func tellLanguage(_ api: BackendAPI) async {
        let key = "toldLanguage", now = currentLanguage
        guard let told = UserDefaults.standard.string(forKey: key) else { UserDefaults.standard.set(now, forKey: key); return }
        guard told != now, (try? await api.rpc("push_language", ["p_language": now])) != nil else { return }
        UserDefaults.standard.set(now, forKey: key)
    }

    // MARK: What was already announced

    private var seen: [String]? { UserDefaults.standard.stringArray(forKey: Self.seenKey) }
    func remember(_ ids: [String]) {
        let old = seen ?? []; let have = Set(old)
        let new = ids.filter { !have.contains($0) }
        if seen == nil || !new.isEmpty { UserDefaults.standard.set(Array((old + new).suffix(300)), forKey: Self.seenKey) }
    }
    func forgetAll() {
        UserDefaults.standard.removeObject(forKey: Self.seenKey)
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskId)
    }

    // MARK: Background

    func scheduleCheck() {
        let request = BGAppRefreshTaskRequest(identifier: Self.taskId)
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func checkInBackground() async {
        guard let user = AuthStore.shared.session?.userId, AccountInfo.cached(user)?.role != .superAdmin else { return }
        scheduleCheck()
        await refreshStatus()
        guard isAllowed else { return }
        let api = BackendAPI(auth: .shared)
        guard let prefs = try? await api.notificationPrefs(), let recent = try? await api.activities(ActivityFilter(), limit: 20) else { return }
        let fresh = Self.fresh(recent, seen: seen, prefs: prefs)
        for item in fresh.prefix(3) {
            post(id: item.id, title: item.displayTitle, body: [item.productName, item.venueName].compactMap { $0 }.joined(separator: " · "), sound: prefs.sound)
        }
        if fresh.count > 3 { post(id: "more", title: "Gastro Smart", body: tr("%d more new activities", fresh.count - 3), sound: false) }
        remember(recent.map { $0.id })
    }

    /// Nothing is announced on the very first check: everything is "new" then.
    static func fresh(_ recent: [ActivityItem], seen: [String]?, prefs: NotificationPrefs) -> [ActivityItem] {
        guard let seen else { return [] }
        let have = Set(seen)
        return recent.filter { !have.contains($0.id) && prefs.wants($0) }
    }

    // MARK: Delegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier == "test" ? [.banner, .sound] : []
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier
        guard UUID(uuidString: id) != nil else { return }
        await MainActor.run { self.openActivityId = id }
    }
}
