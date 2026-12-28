import Foundation
import GRDB
import Testing
@testable import Landit

/// Fixed week for the weekly review (KIN-28): Sunday 2026-10-11 18:00 UTC.
private enum WeekFixture {
    static let now = Date(timeIntervalSince1970: 1_791_741_600)
    static let day: TimeInterval = 86_400

    static var utc: TimeZone { TimeZone(identifier: "UTC")! }

    static func calendar(_ id: Calendar.Identifier = .gregorian, zone: TimeZone = utc) -> Calendar {
        var calendar = Calendar(identifier: id)
        calendar.timeZone = zone
        return calendar
    }

    /// Writer-identical countdown formatter, pinned to UTC for the test.
    static func dayFormatter(calendar: Calendar? = nil) -> DateFormatter {
        let formatter = StoredDay.makeWriterFormatter()
        formatter.timeZone = utc
        if let calendar { formatter.calendar = calendar }
        return formatter
    }

    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    static func daysAgo(_ days: Int, from date: Date = now) -> Date {
        date.addingTimeInterval(-Double(days) * day)
    }

    static func build(
        _ database: AppDatabase,
        now: Date = now,
        calendar: Calendar = calendar(),
        formatter: DateFormatter? = nil
    ) async throws -> WeeklyReview {
        try await database.dbWriter.read { db in
            try WeeklyReviewBuilder.build(
                db, now: now, calendar: calendar, dayFormatter: formatter ?? dayFormatter()
            )
        }
    }

    // MARK: Inserts

    static func insertApp(_ db: Database, id: String, status: String, appliedAt: String?) throws {
        var app = Application.new(id: id, title: "Engineer", company: "Realcorp \(id)", platform: "test")
        app.status = status
        app.appliedAt = appliedAt
        try app.insert(db)
    }

    static func insertSession(_ db: Database, id: String, date: String, sample: Bool = false) throws {
        var session = SampleDataSeeder.sessions(now: now)[0]
        session.id = id
        session.date = date
        session.applicationId = nil
        try session.insert(db)
        if sample {
            try db.execute(sql: "UPDATE interviewSessions SET isSample = 1 WHERE id = ?", arguments: [id])
        }
    }

    static func insertCountdown(_ db: Database, id: String, day: Date, formatter: DateFormatter) throws {
        let item = InterviewCountdownItem(
            id: id, company: "Realcorp", role: "Engineer",
            interviewDate: formatter.string(from: day),
            notificationsEnabled: true, createdAt: nil, updatedAt: nil
        )
        try item.insert(db)
    }

    /// Sample data first (the seeder refuses once real rows exist), then a week of real rows.
    static func seededWeek() async throws -> AppDatabase {
        let database = try AppDatabase.makeEmpty()
        #expect(try await SampleDataSeeder.seed(into: database, now: now))
        let formatter = dayFormatter()
        try await database.dbWriter.write { db in
            try insertApp(db, id: "real-1", status: "applied", appliedAt: iso(now))
            try insertApp(db, id: "real-2", status: "interviewing", appliedAt: iso(daysAgo(1)))
            try insertApp(db, id: "real-3", status: "rejected", appliedAt: iso(daysAgo(2)))
            try insertApp(db, id: "real-4", status: "applied", appliedAt: iso(daysAgo(3)))
            try insertApp(db, id: "real-old", status: "applied", appliedAt: iso(daysAgo(8)))
            try insertApp(db, id: "real-matched", status: "matched", appliedAt: nil)

            for (index, days) in [0, 1, 2, 3, 10].enumerated() {
                try insertSession(db, id: "real-session-\(index)", date: iso(daysAgo(days)))
            }
            // A sample session on day -4 would extend the streak (and practice count) if counted.
            try insertSession(db, id: "sample-extra", date: iso(daysAgo(4)), sample: true)

            try insertCountdown(db, id: "cd-2", day: daysAgo(2), formatter: formatter)
            try insertCountdown(db, id: "cd-7", day: daysAgo(7), formatter: formatter)
            try insertCountdown(db, id: "cd-today", day: now, formatter: formatter)
            try insertCountdown(db, id: "cd-tomorrow", day: daysAgo(-1), formatter: formatter)
        }
        return database
    }
}

@Suite("Weekly review builder")
struct WeeklyReviewBuilderTests {
    @Test func fixtureWeekNumbers() async throws {
        let database = try await WeekFixture.seededWeek()
        let review = try await WeekFixture.build(database)

        #expect(review.applicationsSent == 4)
        #expect(review.practiceSessions == 4)
        #expect(review.interviewsThisWeek == 2)
        #expect(review.respondedCount == 2)
        #expect(review.appliedTotal == 5)
        #expect(review.responseRate == 0.4)
        #expect(review.practiceStreak == 4)
        #expect(review.windowEnd == WeekFixture.now)
        #expect(review.windowStart == Date(timeIntervalSince1970: 1_791_158_400))
        #expect(WeeklyReviewBuilder.EncouragementBucket.interviews.lines.contains(review.encouragement))
    }

    @Test func ignoresStreakDataTable() async throws {
        let database = try await WeekFixture.seededWeek()
        try await database.dbWriter.write { db in
            try db.execute(sql: "UPDATE streakData SET currentStreak = 99, longestStreak = 99")
        }
        let review = try await WeekFixture.build(database)
        #expect(review.practiceStreak == 4)
    }

    @Test func sampleRowsAreExcluded() async throws {
        let database = try await WeekFixture.seededWeek()
        let before = try await WeekFixture.build(database)
        try await database.dbWriter.write { db in
            try db.execute(sql: "UPDATE applications SET isSample = 1 WHERE id = 'real-2'")
        }
        let after = try await WeekFixture.build(database)

        #expect(after.applicationsSent == before.applicationsSent - 1)
        #expect(after.practiceSessions == before.practiceSessions)
        #expect(after.interviewsThisWeek == before.interviewsThisWeek)
        #expect(after.practiceStreak == before.practiceStreak)

        let (responded, applied) = try await database.dbWriter.read { db -> (Int, Int) in
            let responded = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM applications WHERE isSample = 0 AND appliedAt IS NOT NULL
                AND status IN ('interviewing','offer','rejected')
                """) ?? -1
            let applied = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM applications WHERE isSample = 0 AND appliedAt IS NOT NULL
                AND status IN ('applied','interviewing','offer','rejected')
                """) ?? -1
            return (responded, applied)
        }
        #expect(after.respondedCount == responded)
        #expect(after.appliedTotal == applied)
    }

    @Test func onlySampleDataLooksLikeAnEmptyWeek() async throws {
        let database = try AppDatabase.makeEmpty()
        #expect(try await SampleDataSeeder.seed(into: database, now: WeekFixture.now))
        let review = try await WeekFixture.build(database)
        #expect(review.applicationsSent == 0)
        #expect(review.practiceSessions == 0)
        #expect(review.practiceStreak == 0)
        #expect(review.responseRate == nil)
    }

    @Test func emptyDatabase() async throws {
        let database = try AppDatabase.makeEmpty()
        let review = try await WeekFixture.build(database)
        #expect(review.applicationsSent == 0)
        #expect(review.interviewsThisWeek == 0)
        #expect(review.practiceSessions == 0)
        #expect(review.responseRate == nil)
        #expect(review.appliedTotal == 0)
        #expect(review.practiceStreak == 0)
        #expect(WeeklyReviewBuilder.EncouragementBucket.quiet.lines.contains(review.encouragement))
    }

    @Test func windowBoundaries() async throws {
        let database = try AppDatabase.makeEmpty()
        let start = Date(timeIntervalSince1970: 1_791_158_400) // 2026-10-05 00:00 UTC
        try await database.dbWriter.write { db in
            try WeekFixture.insertApp(db, id: "at-start", status: "applied", appliedAt: WeekFixture.iso(start))
            try WeekFixture.insertApp(db, id: "before", status: "applied", appliedAt: WeekFixture.iso(start.addingTimeInterval(-1)))
            try WeekFixture.insertApp(db, id: "legacy-in", status: "applied", appliedAt: "2026-10-05 08:30:00")
            try WeekFixture.insertApp(db, id: "legacy-out", status: "applied", appliedAt: "2026-10-04 23:30:00")
            try WeekFixture.insertApp(db, id: "future", status: "applied", appliedAt: WeekFixture.iso(WeekFixture.now.addingTimeInterval(60)))
        }
        let review = try await WeekFixture.build(database)
        #expect(review.applicationsSent == 2)
    }

    @Test func legacySpaceFormSessionCountsTowardStreak() async throws {
        let database = try AppDatabase.makeEmpty()
        try await database.dbWriter.write { db in
            try WeekFixture.insertSession(db, id: "legacy", date: "2026-10-11 10:00:00")
            try WeekFixture.insertSession(db, id: "iso", date: WeekFixture.iso(WeekFixture.daysAgo(1)))
        }
        let review = try await WeekFixture.build(database)
        #expect(review.practiceStreak == 2)
        #expect(review.practiceSessions == 2)
    }

    // MARK: Streak (pure)

    @Test func streakNeedsTodayOrYesterday() {
        let cal = WeekFixture.calendar()
        let now = WeekFixture.now
        #expect(PracticeStreak.current(
            sessionDays: [WeekFixture.daysAgo(2), WeekFixture.daysAgo(3)], now: now, calendar: cal) == 0)
        #expect(PracticeStreak.current(sessionDays: [WeekFixture.daysAgo(1)], now: now, calendar: cal) == 1)
        #expect(PracticeStreak.current(sessionDays: [], now: now, calendar: cal) == 0)
    }

    @Test func streakCountsADayOnce() {
        let cal = WeekFixture.calendar()
        let now = WeekFixture.now
        let days = [now, now.addingTimeInterval(-3600), WeekFixture.daysAgo(1)]
        #expect(PracticeStreak.current(sessionDays: days, now: now, calendar: cal) == 2)
    }

    @Test func streakUsesLocalMidnight() throws {
        let la = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let cal = WeekFixture.calendar(zone: la)
        // 2026-10-11 12:00 PDT
        let now = Date(timeIntervalSince1970: 1_791_745_200)
        let beforeMidnight = Date(timeIntervalSince1970: 1_791_701_940) // 2026-10-10 23:59 PDT
        let afterMidnight = Date(timeIntervalSince1970: 1_791_702_060) // 2026-10-11 00:01 PDT
        #expect(PracticeStreak.current(
            sessionDays: [beforeMidnight, afterMidnight], now: now, calendar: cal) == 2)
        // Same instants are one UTC day, so a UTC calendar sees a single day.
        #expect(PracticeStreak.current(
            sessionDays: [beforeMidnight, afterMidnight], now: now, calendar: WeekFixture.calendar()) == 1)
    }

    @Test func streakAcrossFallBackDay() throws {
        let la = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let cal = WeekFixture.calendar(zone: la)
        // 2026-11-02 12:00 PST; DST ended 2026-11-01.
        let now = Date(timeIntervalSince1970: 1_793_649_600)
        let days = (0..<4).compactMap { cal.date(byAdding: .day, value: -$0, to: now) }
        #expect(PracticeStreak.current(sessionDays: days, now: now, calendar: cal) == 4)
    }

    // MARK: Non-Gregorian countdown writer

    @Test func buddhistCalendarCountdownIsCounted() async throws {
        let buddhist = WeekFixture.calendar(.buddhist)
        let writer = WeekFixture.dayFormatter(calendar: buddhist)
        let stored = writer.string(from: WeekFixture.now)
        #expect(stored.hasPrefix("2569"))
        #expect(stored != WeekFixture.dayFormatter(calendar: WeekFixture.calendar()).string(from: WeekFixture.now))

        let database = try AppDatabase.makeEmpty()
        try await database.dbWriter.write { db in
            try WeekFixture.insertCountdown(db, id: "be-today", day: WeekFixture.now, formatter: writer)
        }
        let review = try await WeekFixture.build(database, calendar: buddhist, formatter: writer)
        #expect(review.interviewsThisWeek == 1)

        let window = WeeklyReviewBuilder.window(now: WeekFixture.now, calendar: buddhist)
        let label = WeeklyReviewBuilder.rangeLabel(
            start: window.start, end: window.end, calendar: buddhist, locale: Locale(identifier: "en_US")
        )
        let reference = DateIntervalFormatter()
        var refCal = buddhist
        refCal.locale = Locale(identifier: "en_US")
        reference.calendar = refCal
        reference.locale = Locale(identifier: "en_US")
        reference.timeZone = buddhist.timeZone
        reference.dateTemplate = "MMMd"
        #expect(!label.isEmpty)
        #expect(label == reference.string(
            from: buddhist.startOfDay(for: window.start), to: buddhist.startOfDay(for: window.end)))
    }

    // MARK: Range label

    @Test func rangeLabelForFixtureWeek() {
        let cal = WeekFixture.calendar()
        let window = WeeklyReviewBuilder.window(now: WeekFixture.now, calendar: cal)
        let label = WeeklyReviewBuilder.rangeLabel(
            start: window.start, end: window.end, calendar: cal, locale: Locale(identifier: "en_US_POSIX")
        )
        // DateIntervalFormatter's dash spacing varies by OS (thin/narrow spaces), so normalise.
        let normalized = label.unicodeScalars
            .filter { !CharacterSet.whitespaces.contains($0) }
            .map(String.init).joined()
        #expect(normalized == "Oct5–11")
    }

    // MARK: Encouragement

    private func activity(sent: Int = 0, interviews: Int = 0, practice: Int = 0, streak: Int = 0) -> WeeklyActivity {
        WeeklyActivity(applicationsSent: sent, interviewsThisWeek: interviews, practiceSessions: practice, practiceStreak: streak)
    }

    @Test func encouragementIsDeterministicPerWeek() {
        let a = activity(sent: 3)
        #expect(WeeklyReviewBuilder.encouragement(for: a, weekKey: 107_405)
            == WeeklyReviewBuilder.encouragement(for: a, weekKey: 107_405))
        let cal = WeekFixture.calendar()
        #expect(WeeklyReviewBuilder.weekKey(now: WeekFixture.now, calendar: cal)
            == WeeklyReviewBuilder.weekKey(now: WeekFixture.now.addingTimeInterval(-3600), calendar: cal))
    }

    @Test func encouragementBucketPrecedence() {
        typealias B = WeeklyReviewBuilder.EncouragementBucket
        #expect(WeeklyReviewBuilder.bucket(for: activity()) == B.quiet)
        #expect(WeeklyReviewBuilder.bucket(for: activity(practice: 1)) != B.quiet)
        #expect(WeeklyReviewBuilder.bucket(for: activity(sent: 12, interviews: 1)) == B.interviews)
        #expect(WeeklyReviewBuilder.bucket(for: activity(sent: 12, practice: 5, streak: 5)) == B.highVolume)
        #expect(WeeklyReviewBuilder.bucket(for: activity(practice: 3, streak: 3)) == B.streak)
        #expect(WeeklyReviewBuilder.bucket(for: activity(practice: 1, streak: 1)) == B.practice)
        #expect(WeeklyReviewBuilder.bucket(for: activity(sent: 2)) == B.steady)
    }

    @Test func encouragementLinesHaveNoEmDashes() {
        for bucket in WeeklyReviewBuilder.EncouragementBucket.allCases {
            #expect(bucket.lines.count >= 2)
            for line in bucket.lines { #expect(!line.contains("—")) }
        }
    }
}
