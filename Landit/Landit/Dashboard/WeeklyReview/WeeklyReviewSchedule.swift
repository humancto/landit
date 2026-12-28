import Foundation

/// When and how the weekly review notification fires: Sunday 18:00 local (KIN-28).
enum WeeklyReviewSchedule {
    static let identifier = "weekly-review"
    static let actionKey = "action"
    static let actionValue = "weeklyReview"

    /// Weekday 1 is Sunday in every calendar `Calendar.current` can be on macOS.
    static let weekday = 1
    static let hour = 18
    static let minute = 0

    static let title = "Your week in review is ready"
    static let body = "See your applications, interviews and practice from the past 7 days."

    /// Routed by `NotificationManager.route(section:action:)`: Dashboard, then the sheet.
    static let userInfo: [String: String] = ["section": "dashboard", actionKey: actionValue]

    /// Components for a repeating `UNCalendarNotificationTrigger`. No calendar and no
    /// time zone are attached, so the system matches them in the user's current
    /// calendar and zone (following DST), exactly like `nextFireDate` with `.current`.
    static func triggerComponents() -> DateComponents {
        DateComponents(hour: hour, minute: minute, weekday: weekday)
    }

    /// The next instant strictly after `date` that matches the trigger in `calendar`.
    static func nextFireDate(after date: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(after: date, matching: triggerComponents(), matchingPolicy: .nextTime)
    }
}
