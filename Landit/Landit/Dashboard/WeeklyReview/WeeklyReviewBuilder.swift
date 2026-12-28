import Foundation
import GRDB

// MARK: - Model

/// Everything the weekly review card shows, as a pure value (KIN-28).
///
/// Counts only: no company names, roles or free text, so the card is safe to
/// share. Built locally from the database, no AI involved.
struct WeeklyReview: Equatable, Sendable {
    /// Start of the first day in the window (local midnight six days before `windowEnd`).
    let windowStart: Date
    /// The moment the review was built.
    let windowEnd: Date
    let applicationsSent: Int
    /// Countdown interviews dated in the window, up to and including today.
    let interviewsThisWeek: Int
    let practiceSessions: Int
    /// All-time response rate, or nil when nothing has been applied to yet.
    let responseRate: Double?
    let respondedCount: Int
    let appliedTotal: Int
    /// Consecutive days with at least one practice session, ending today or yesterday.
    let practiceStreak: Int
    let encouragement: String
    let rangeLabel: String
}

/// The four weekly numbers the encouragement line depends on.
struct WeeklyActivity: Equatable, Sendable {
    var applicationsSent: Int
    var interviewsThisWeek: Int
    var practiceSessions: Int
    var practiceStreak: Int
}

// MARK: - Stored day strings

/// Parses `interviewCountdowns.interviewDate` strings.
///
/// Those strings are written with `dateFormat = "yyyy-MM-dd"` and the default
/// locale, calendar and time zone by `CalendarScanner.addToCountdowns`
/// (`Interview/CalendarScanner.swift`) and `UpcomingInterviewsView.addManualCountdown`
/// (`Interview/Views/UpcomingInterviewsView.swift`). The formatter here must match
/// them exactly: if either writer changes its formatter, change this one too.
/// (`DateFormatter.yyyyMMdd` in `Analytics/InterviewCountdown.swift` is only the
/// reader used by `CountdownStore.fetchUpcoming`, not a writer.)
///
/// The writers are not Gregorian-pinned, so on a Buddhist-calendar Mac the stored
/// year is 2569. The builder therefore never formats its own bounds; it parses the
/// stored strings and compares `Date`s.
enum StoredDay {
    static func makeWriterFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    static func parse(_ string: String, with formatter: DateFormatter) -> Date? {
        formatter.date(from: string)
    }
}

// MARK: - Builder

/// Computes the weekly review from the local database. Pure over one read
/// transaction, so every number comes from the same snapshot.
enum WeeklyReviewBuilder {
    /// Statuses that count as a response from the employer.
    ///
    /// `rejected` counts as a response: the company did answer. If a separate
    /// "ghosted" status is ever added it must stay out of this list (and in the
    /// denominator), because silence is not a response.
    static let respondedStatuses = ["interviewing", "offer", "rejected"]
    /// Statuses of applications that were actually sent.
    static let appliedStatuses = ["applied", "interviewing", "offer", "rejected"]

    // MARK: Entry points

    static func build(
        database: AppDatabase,
        now: Date = .now,
        calendar: Calendar = .current
    ) async throws -> WeeklyReview {
        try await database.dbWriter.read { db in
            try build(db, now: now, calendar: calendar, dayFormatter: StoredDay.makeWriterFormatter())
        }
    }

    /// Builds the review inside the caller's read transaction.
    ///
    /// - Parameter dayFormatter: parses countdown `interviewDate` strings; in the app
    ///   this is `StoredDay.makeWriterFormatter()`.
    static func build(
        _ db: Database,
        now: Date,
        calendar: Calendar,
        dayFormatter: DateFormatter
    ) throws -> WeeklyReview {
        let (start, end) = window(now: now, calendar: calendar)
        let iso = ISO8601DateFormatter()
        let bounds: StatementArguments = ["start": iso.string(from: start), "end": iso.string(from: end)]

        let applicationsSent = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM applications
            WHERE isSample = 0 AND appliedAt IS NOT NULL
              AND datetime(appliedAt) >= datetime(:start)
              AND datetime(appliedAt) <= datetime(:end)
            """, arguments: bounds) ?? 0

        let practiceSessions = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM interviewSessions
            WHERE isSample = 0
              AND datetime(date) >= datetime(:start)
              AND datetime(date) <= datetime(:end)
            """, arguments: bounds) ?? 0

        // Countdowns have no isSample column; the sample seeder never writes them.
        let firstDay = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: end)
        let interviewDays = try String.fetchAll(db, sql: "SELECT interviewDate FROM interviewCountdowns")
        let interviewsThisWeek = interviewDays.reduce(into: 0) { count, raw in
            guard let date = StoredDay.parse(raw, with: dayFormatter) else { return }
            let day = calendar.startOfDay(for: date)
            if day >= firstDay && day <= today { count += 1 }
        }

        let respondedList = respondedStatuses.map { "'\($0)'" }.joined(separator: ",")
        let appliedList = appliedStatuses.map { "'\($0)'" }.joined(separator: ",")
        let rateRow = try Row.fetchOne(db, sql: """
            SELECT
              COALESCE(SUM(CASE WHEN status IN (\(respondedList)) THEN 1 ELSE 0 END), 0) AS responded,
              COALESCE(SUM(CASE WHEN status IN (\(appliedList)) THEN 1 ELSE 0 END), 0) AS applied
            FROM applications
            WHERE isSample = 0 AND appliedAt IS NOT NULL
            """)
        let respondedCount: Int = rateRow?["responded"] ?? 0
        let appliedTotal: Int = rateRow?["applied"] ?? 0
        let responseRate: Double? = appliedTotal > 0 ? Double(respondedCount) / Double(appliedTotal) : nil

        let sessionInstants = try PracticeStreak.sessionInstants(db)
        let streak = PracticeStreak.current(sessionDays: sessionInstants, now: now, calendar: calendar)

        let activity = WeeklyActivity(
            applicationsSent: applicationsSent,
            interviewsThisWeek: interviewsThisWeek,
            practiceSessions: practiceSessions,
            practiceStreak: streak
        )

        return WeeklyReview(
            windowStart: start,
            windowEnd: end,
            applicationsSent: applicationsSent,
            interviewsThisWeek: interviewsThisWeek,
            practiceSessions: practiceSessions,
            responseRate: responseRate,
            respondedCount: respondedCount,
            appliedTotal: appliedTotal,
            practiceStreak: streak,
            encouragement: encouragement(for: activity, weekKey: weekKey(now: now, calendar: calendar)),
            rangeLabel: rangeLabel(start: start, end: end, calendar: calendar)
        )
    }

    // MARK: Window

    /// Seven calendar days including today: local midnight six days ago through `now`.
    static func window(now: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let sixDaysAgo = calendar.date(byAdding: .day, value: -6, to: now) ?? now.addingTimeInterval(-6 * 86_400)
        return (calendar.startOfDay(for: sixDaysAgo), now)
    }

    // MARK: Range label

    /// "Oct 5 – 11" style label over the window's days, in `calendar`.
    static func rangeLabel(start: Date, end: Date, calendar: Calendar, locale: Locale = .current) -> String {
        let formatter = DateIntervalFormatter()
        var cal = calendar
        cal.locale = locale
        formatter.calendar = cal
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateTemplate = "MMMd"
        return formatter.string(from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end))
    }

    // MARK: Encouragement

    /// Encouragement buckets in precedence order. AI-free: lines are fixed text.
    enum EncouragementBucket: CaseIterable, Sendable {
        case quiet, interviews, highVolume, streak, practice, steady

        var lines: [String] {
            switch self {
            case .quiet:
                return [
                    "A quiet week is fine. One small step tomorrow gets things moving again.",
                    "Rest counts too. Pick one role to apply for this week.",
                    "Fresh week ahead. A single practice session is a great restart.",
                ]
            case .interviews:
                return [
                    "Interviews on the board. Your work is turning into conversations.",
                    "You got in the room this week. Keep that momentum going.",
                    "Interviews happened. Note what went well while it is fresh.",
                ]
            case .highVolume:
                return [
                    "Double-digit applications this week. That is real volume.",
                    "Ten or more applications sent. Consistency like this pays off.",
                ]
            case .streak:
                return [
                    "Your practice streak is building. Keep the chain going.",
                    "Days of practice in a row. That habit shows in interviews.",
                ]
            case .practice:
                return [
                    "You practiced this week. Every rep makes the real thing easier.",
                    "Practice logged. Small sessions add up fast.",
                ]
            case .steady:
                return [
                    "Steady progress this week. Keep showing up.",
                    "Another week of moving forward. Nice work.",
                    "Progress made. Next week builds on this one.",
                ]
            }
        }
    }

    /// The first matching bucket: quiet, interviews, 10+ applications, streak of 3+,
    /// any practice, then steady. Streak comes before practice because a streak of
    /// 3+ always implies practice this week and would otherwise be unreachable.
    static func bucket(for activity: WeeklyActivity) -> EncouragementBucket {
        if activity.applicationsSent == 0 && activity.interviewsThisWeek == 0 && activity.practiceSessions == 0 {
            return .quiet
        }
        if activity.interviewsThisWeek > 0 { return .interviews }
        if activity.applicationsSent >= 10 { return .highVolume }
        if activity.practiceStreak >= 3 { return .streak }
        if activity.practiceSessions > 0 { return .practice }
        return .steady
    }

    /// Stable per ISO-style week of `calendar`, so the line does not change on reopen.
    static func weekKey(now: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        return (parts.yearForWeekOfYear ?? 0) * 53 + (parts.weekOfYear ?? 0)
    }

    static func encouragement(for activity: WeeklyActivity, weekKey: Int) -> String {
        let lines = bucket(for: activity).lines
        let index = ((weekKey % lines.count) + lines.count) % lines.count
        return lines[index]
    }
}

// MARK: - Previews and tests

#if DEBUG
extension WeeklyReview {
    private static let previewStart = Date(timeIntervalSince1970: 1_791_158_400) // 2026-10-05 00:00 UTC
    private static let previewEnd = Date(timeIntervalSince1970: 1_791_741_600) // 2026-10-11 18:00 UTC

    private static func preview(
        sent: Int, interviews: Int, practice: Int, responded: Int, applied: Int, streak: Int
    ) -> WeeklyReview {
        let activity = WeeklyActivity(
            applicationsSent: sent, interviewsThisWeek: interviews,
            practiceSessions: practice, practiceStreak: streak
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return WeeklyReview(
            windowStart: previewStart,
            windowEnd: previewEnd,
            applicationsSent: sent,
            interviewsThisWeek: interviews,
            practiceSessions: practice,
            responseRate: applied > 0 ? Double(responded) / Double(applied) : nil,
            respondedCount: responded,
            appliedTotal: applied,
            practiceStreak: streak,
            encouragement: WeeklyReviewBuilder.encouragement(for: activity, weekKey: 0),
            rangeLabel: WeeklyReviewBuilder.rangeLabel(
                start: previewStart, end: previewEnd, calendar: calendar, locale: Locale(identifier: "en_US")
            )
        )
    }

    static let previewEmpty = preview(sent: 0, interviews: 0, practice: 0, responded: 0, applied: 0, streak: 0)
    static let previewQuiet = preview(sent: 0, interviews: 0, practice: 0, responded: 3, applied: 12, streak: 0)
    static let previewPopulated = preview(sent: 4, interviews: 1, practice: 2, responded: 2, applied: 5, streak: 4)
    static let previewLarge = preview(sent: 128, interviews: 12, practice: 104, responded: 40, applied: 40, streak: 365)
}
#endif
