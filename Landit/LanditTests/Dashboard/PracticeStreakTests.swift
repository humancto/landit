import Foundation
import GRDB
import Testing
@testable import Landit

@Suite("Practice streak")
struct PracticeStreakTests {
    private static let utc = TimeZone(identifier: "UTC")!
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        return c
    }

    private static func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private static func insertSession(_ db: Database, id: String, at date: Date, sample: Bool = false) throws {
        var session = SampleDataSeeder.sessions(now: date)[0]
        session.id = id
        session.date = ISO8601DateFormatter().string(from: date)
        session.applicationId = nil
        try session.insert(db)
        try db.execute(
            sql: "UPDATE interviewSessions SET isSample = ? WHERE id = ?",
            arguments: [sample ? 1 : 0, id]
        )
    }

    @Test func streakIncrementsAfterCompletedSession() async throws {
        let database = try AppDatabase.makeEmpty()
        let now = Self.date(2026, 10, 11)
        let before = try await PracticeStreak.fetch(database: database, now: now, calendar: Self.calendar)
        #expect(before.current == 0)

        try await database.dbWriter.write { db in
            try Self.insertSession(db, id: "s-yesterday", at: Self.date(2026, 10, 10))
        }
        let one = try await PracticeStreak.fetch(database: database, now: now, calendar: Self.calendar)
        #expect(one.current == 1)

        try await database.dbWriter.write { db in
            try Self.insertSession(db, id: "s-today", at: now)
        }
        let two = try await PracticeStreak.fetch(database: database, now: now, calendar: Self.calendar)
        #expect(two.current == 2)
        #expect(two.longest == 2)
    }

    @Test func sampleSessionsDoNotCount() async throws {
        let database = try AppDatabase.makeEmpty()
        let now = Self.date(2026, 10, 11)
        try await database.dbWriter.write { db in
            try Self.insertSession(db, id: "sample-1", at: now, sample: true)
            try Self.insertSession(db, id: "sample-2", at: Self.date(2026, 10, 10), sample: true)
        }
        let result = try await PracticeStreak.fetch(database: database, now: now, calendar: Self.calendar)
        #expect(result == PracticeStreak.Result(current: 0, longest: 0))
    }

    @Test func consecutiveDaysAcrossMonthBoundary() {
        let days = [Self.date(2026, 9, 29), Self.date(2026, 9, 30), Self.date(2026, 10, 1), Self.date(2026, 10, 2)]
        let now = Self.date(2026, 10, 2, hour: 20)
        #expect(PracticeStreak.current(sessionDays: days, now: now, calendar: Self.calendar) == 4)
        #expect(PracticeStreak.longest(sessionDays: days, calendar: Self.calendar) == 4)
    }

    @Test func gapBreaksCurrentButKeepsLongest() {
        let days = [
            Self.date(2026, 8, 30), Self.date(2026, 8, 31), Self.date(2026, 9, 1), Self.date(2026, 9, 2),
            Self.date(2026, 10, 10),
        ]
        let now = Self.date(2026, 10, 11)
        #expect(PracticeStreak.current(sessionDays: days, now: now, calendar: Self.calendar) == 1)
        #expect(PracticeStreak.longest(sessionDays: days, calendar: Self.calendar) == 4)
    }

    @Test func staleSessionsGiveZeroCurrent() {
        let days = [Self.date(2026, 10, 8)]
        #expect(PracticeStreak.current(sessionDays: days, now: Self.date(2026, 10, 11), calendar: Self.calendar) == 0)
        #expect(PracticeStreak.longest(sessionDays: [], calendar: Self.calendar) == 0)
    }
}
