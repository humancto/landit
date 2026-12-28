import Foundation
import UserNotifications
import os.log
#if os(macOS)
import AppKit
#endif

@MainActor @Observable
final class NotificationManager: NSObject {
    static let shared = NotificationManager()

    var isAuthorized = false
    var authorizationStatus: UNAuthorizationStatus = .notDetermined
    var lastError: String?

    // Notification preferences (persisted in UserDefaults)
    var discoveryNotifications: Bool {
        get { UserDefaults.standard.bool(forKey: "notify_discovery") }
        set { UserDefaults.standard.set(newValue, forKey: "notify_discovery") }
    }
    var followUpNotifications: Bool {
        get { UserDefaults.standard.object(forKey: "notify_followups") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notify_followups") }
    }
    var ghostNotifications: Bool {
        get { UserDefaults.standard.object(forKey: "notify_ghosts") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notify_ghosts") }
    }
    var countdownNotifications: Bool {
        get { UserDefaults.standard.object(forKey: "notify_countdowns") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notify_countdowns") }
    }
    var weeklyReviewNotifications: Bool {
        get { UserDefaults.standard.object(forKey: "notify_weekly_review") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "notify_weekly_review")
            syncWeeklyReviewSchedule()
        }
    }

    private nonisolated static let logger = Logger(subsystem: "com.landit.app", category: "Notifications")

    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
        Task { await checkStatus() }
    }

    // MARK: - Authorization

    func requestAuthorization() async {
        // Check current state first — if already determined, we cannot re-prompt.
        let current = await Self.currentAuthorizationStatus()
        authorizationStatus = current
        if current == .denied {
            lastError = "Notifications are disabled in System Settings. Click \"Open System Settings\" to enable them for Landit."
            isAuthorized = false
            return
        }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            let refreshed = await Self.currentAuthorizationStatus()
            authorizationStatus = refreshed
            isAuthorized = refreshed == .authorized
            if !granted {
                lastError = "Permission was not granted. You can enable notifications in System Settings."
            } else {
                lastError = nil
                syncWeeklyReviewSchedule()
                // Fire an immediate confirmation so users see it works
                sendTestNotification(title: "Notifications enabled", body: "Landit will alert you about follow-ups, interviews, and new matches.")
            }
        } catch {
            isAuthorized = false
            lastError = "Could not request permission: \(error.localizedDescription)"
        }
    }

    func checkStatus() async {
        let status = await Self.currentAuthorizationStatus()
        authorizationStatus = status
        isAuthorized = status == .authorized
    }

    /// Reads the authorization status without letting the non-Sendable `UNNotificationSettings`
    /// cross an isolation boundary (older SDKs, e.g. macOS 15.5 / Xcode 16.4, do not mark it
    /// Sendable). Only the Sendable `UNAuthorizationStatus` leaves this function.
    private nonisolated static func currentAuthorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    /// Send a one-shot test notification so users can verify notifications are wired.
    func sendTestNotification(title: String = "Landit test", body: String = "This is a test notification.") {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let req = UNNotificationRequest(identifier: "test-\(UUID().uuidString.prefix(8))", content: content, trigger: trigger)
        center.add(req) { [weak self] error in
            if let error {
                Task { @MainActor in self?.lastError = "Delivery failed: \(error.localizedDescription)" }
            }
        }
    }

    /// Open macOS System Settings directly to the Notifications pane for Landit.
    func openSystemNotificationSettings() {
        #if os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    // MARK: - Follow-Up Reminders

    func scheduleFollowUpReminder(applicationId: String, company: String, role: String, date: Date) {
        guard isAuthorized && followUpNotifications else { return }

        let content = UNMutableNotificationContent()
        content.title = "Follow-up Reminder"
        content.body = "Time to follow up on \(role) at \(company)"
        content.sound = .default
        content.categoryIdentifier = "FOLLOW_UP"
        content.userInfo = Self.followUpUserInfo(applicationId: applicationId)

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)

        let request = UNNotificationRequest(identifier: "followup-\(applicationId)", content: content, trigger: trigger)
        center.add(request)
    }

    // MARK: - Interview Countdown

    func scheduleInterviewCountdown(countdownId: String, company: String, role: String, date: Date) {
        guard isAuthorized && countdownNotifications else { return }

        // 24 hours before
        if let dayBefore = Calendar.current.date(byAdding: .hour, value: -24, to: date), dayBefore > Date() {
            let content = UNMutableNotificationContent()
            content.title = "Interview Tomorrow"
            content.body = "\(role.isEmpty ? "Interview" : role) at \(company) is tomorrow"
            content.sound = .default
            content.userInfo = Self.interviewUserInfo

            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dayBefore)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            center.add(UNNotificationRequest(identifier: "countdown-24h-\(countdownId)", content: content, trigger: trigger))
        }

        // 1 hour before
        if let hourBefore = Calendar.current.date(byAdding: .hour, value: -1, to: date), hourBefore > Date() {
            let content = UNMutableNotificationContent()
            content.title = "Interview in 1 Hour"
            content.body = "\(role.isEmpty ? "Interview" : role) at \(company) starts in 1 hour"
            content.sound = .default
            content.userInfo = Self.interviewUserInfo

            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: hourBefore)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            center.add(UNNotificationRequest(identifier: "countdown-1h-\(countdownId)", content: content, trigger: trigger))
        }
    }

    // MARK: - Weekly Review

    /// Registers (or removes) the repeating Sunday 18:00 "week in review" request.
    /// The fixed identifier makes every call a replace, so calling it on each launch,
    /// toggle change or scheduler restart never duplicates the request.
    func syncWeeklyReviewSchedule() {
        guard isAuthorized && weeklyReviewNotifications else {
            center.removePendingNotificationRequests(withIdentifiers: [WeeklyReviewSchedule.identifier])
            return
        }

        let content = UNMutableNotificationContent()
        content.title = WeeklyReviewSchedule.title
        content.body = WeeklyReviewSchedule.body
        content.sound = .default
        content.userInfo = WeeklyReviewSchedule.userInfo

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: WeeklyReviewSchedule.triggerComponents(),
            repeats: true
        )
        let request = UNNotificationRequest(identifier: WeeklyReviewSchedule.identifier, content: content, trigger: trigger)
        center.add(request) { [weak self] error in
            if let error {
                Self.logger.error("Weekly review scheduling failed: code \((error as NSError).code)")
                Task { @MainActor in
                    self?.lastError = "Weekly review scheduling failed: \(error.localizedDescription)"
                }
                return
            }
            #if DEBUG
            UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
                let present = requests.contains { $0.identifier == WeeklyReviewSchedule.identifier }
                Self.logger.debug("Weekly review request pending: \(present, privacy: .public)")
            }
            #endif
        }
    }

    // MARK: - Discovery Notifications

    func notifyDiscoveryComplete(newJobs: Int, scoredAboveThreshold: Int) {
        guard isAuthorized && discoveryNotifications && newJobs > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = "New Jobs Discovered"
        content.body = scoredAboveThreshold > 0
            ? "Found \(newJobs) new jobs, \(scoredAboveThreshold) match your criteria"
            : "Found \(newJobs) new jobs"
        content.sound = .default
        content.userInfo = ["section": "jobs"]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        center.add(UNNotificationRequest(identifier: "discovery-\(UUID().uuidString.prefix(8))", content: content, trigger: trigger))
    }

    // MARK: - Ghost Alerts

    func notifyGhostsDetected(count: Int) {
        guard isAuthorized && ghostNotifications && count > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = "Ghost Alert"
        content.body = "\(count) application\(count == 1 ? "" : "s") with no response in 14+ days"
        content.sound = .default
        content.userInfo = Self.ghostUserInfo

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        center.add(UNNotificationRequest(identifier: "ghost-\(UUID().uuidString.prefix(8))", content: content, trigger: trigger))
    }

    // MARK: - Scoring Notifications

    func notifyScoringComplete(count: Int, aboveThreshold: Int) {
        guard isAuthorized && discoveryNotifications && aboveThreshold > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = "Jobs Scored"
        content.body = "\(aboveThreshold) of \(count) jobs scored above your threshold"
        content.sound = .default
        content.userInfo = ["section": "jobs"]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        center.add(UNNotificationRequest(identifier: "scoring-\(UUID().uuidString.prefix(8))", content: content, trigger: trigger))
    }

    // MARK: - Cleanup

    func cancelNotification(id: String) {
        center.removePendingNotificationRequests(withIdentifiers: [id])
    }

    func cancelAll() {
        center.removeAllPendingNotificationRequests()
    }
}

// MARK: - Notification Tap Handling

extension NotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        // Extract plain Strings before any Task so only Sendable values cross isolation.
        let route = Self.route(
            section: userInfo["section"] as? String,
            action: userInfo[WeeklyReviewSchedule.actionKey] as? String
        )
        if route.section != nil || route.opensWeeklyReview {
            Task { @MainActor in
                if let section = route.section {
                    NotificationCenter.default.post(name: .navigateToSection, object: section)
                }
                if route.opensWeeklyReview {
                    // Let the navigation unmount the previous section (and any sheet it
                    // had) first; the root sheet coordinator's settle gate is the real
                    // guarantee, this delay only avoids the common case. `try?` only
                    // swallows CancellationError.
                    await Task.yield()
                    try? await Task.sleep(for: .milliseconds(300))
                    WeeklyReviewPresenter.shared.open()
                }
            }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Show banner even when app is in foreground
        completionHandler([.banner, .sound])
    }
}

/// Where a tapped notification should take the user.
struct NotificationRoute: Equatable, Sendable {
    let section: SidebarSection?
    let opensWeeklyReview: Bool
}

extension NotificationManager {
    // userInfo payloads, kept here so tests can feed exactly what is sent through `route`.
    // Section values must match a `SidebarSection` raw value (or id) or the tap goes nowhere.
    nonisolated static func followUpUserInfo(applicationId: String) -> [String: String] {
        ["section": SidebarSection.followUps.rawValue, "applicationId": applicationId]
    }
    nonisolated static let ghostUserInfo: [String: String] = ["section": SidebarSection.followUps.rawValue]
    nonisolated static let interviewUserInfo: [String: String] = ["section": SidebarSection.upcoming.rawValue]

    /// Legacy section names from before the Prepare hub merge.
    nonisolated static let legacySectionMap: [String: SidebarSection] = [
        "resume": .documents,
        "cover letter": .documents,
        "notes": .documents,
        "ai analysis": .documents,
    ]

    /// Pure mapping from a notification's `section` / `action` userInfo values.
    nonisolated static func route(section sectionName: String?, action: String?) -> NotificationRoute {
        let section = sectionName.flatMap { name in
            SidebarSection.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() || $0.id == name })
                ?? legacySectionMap[name.lowercased()]
        }
        return NotificationRoute(
            section: section,
            opensWeeklyReview: action == WeeklyReviewSchedule.actionValue
        )
    }
}

extension Notification.Name {
    static let navigateToSection = Notification.Name("navigateToSection")
}
