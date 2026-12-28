import Foundation
import GRDB

/// Practice streak derived from saved interview sessions. One source of truth for
/// the Dashboard tile, the Profile overview and the weekly review card.
/// Sample sessions never count.
enum PracticeStreak {
    struct Result: Equatable, Sendable {
        var current: Int
        var longest: Int
    }

    /// Consecutive `calendar` days with at least one session, anchored at today when
    /// today has one, else at yesterday when yesterday has one, else 0.
    static func current(sessionDays: [Date], now: Date, calendar: Calendar) -> Int {
        let days = Set(sessionDays.map { calendar.startOfDay(for: $0) })
        let today = calendar.startOfDay(for: now)
        var cursor: Date
        if days.contains(today) {
            cursor = today
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), days.contains(yesterday) {
            cursor = yesterday
        } else {
            return 0
        }
        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = calendar.startOfDay(for: previous)
        }
        return count
    }

    /// Longest run of consecutive days with a session, ever.
    static func longest(sessionDays: [Date], calendar: Calendar) -> Int {
        let days = Set(sessionDays.map { calendar.startOfDay(for: $0) })
        var best = 0
        for day in days {
            // Only start counting at the first day of a run.
            if let previous = calendar.date(byAdding: .day, value: -1, to: day),
               days.contains(calendar.startOfDay(for: previous)) { continue }
            var length = 0
            var cursor = day
            while days.contains(cursor) {
                length += 1
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = calendar.startOfDay(for: next)
            }
            best = max(best, length)
        }
        return best
    }

    /// Reads non-sample session instants. `date` is ISO-8601 UTC; datetime()
    /// normalises it (and legacy space-separated values) to "YYYY-MM-DD HH:MM:SS".
    static func sessionInstants(_ db: Database) throws -> [Date] {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return try String.fetchAll(db, sql: """
            SELECT datetime(date) FROM interviewSessions
            WHERE isSample = 0 AND datetime(date) IS NOT NULL
            """).compactMap { parser.date(from: $0) }
    }

    static func fetch(_ db: Database, now: Date = Date(), calendar: Calendar = .current) throws -> Result {
        let instants = try sessionInstants(db)
        return Result(
            current: current(sessionDays: instants, now: now, calendar: calendar),
            longest: longest(sessionDays: instants, calendar: calendar)
        )
    }

    static func fetch(database: AppDatabase, now: Date = Date(), calendar: Calendar = .current) async throws -> Result {
        try await database.dbWriter.read { db in try fetch(db, now: now, calendar: calendar) }
    }
}
