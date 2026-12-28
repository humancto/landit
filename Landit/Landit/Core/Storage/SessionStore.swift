import Foundation
import GRDB

actor SessionStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    /// Saves a session. `recordBenchmarkSignal: false` keeps the row out of
    /// the local Benchmarks data (the onboarding warm-up interview).
    func save(_ session: InterviewSession, recordBenchmarkSignal: Bool = true) async throws {
        var mutable = session
        mutable.updatedAt = CachedFormatters.iso8601.string(from: Date())
        let s = mutable
        try await database.dbWriter.write { db in
            try s.save(db)

            // Keep the local Benchmarks section backed by the sessions users
            // actually complete. Placeholder live-interview rows have score 0
            // and are intentionally excluded until feedback is saved.
            guard recordBenchmarkSignal, s.overallScore > 0 else { return }
            let signal = AnonymousSignal.from(completedSession: s)
            try signal.save(db)
            let count = try AnonymousSignal.fetchCount(db)
            if count > AnonymousSignal.maxStoredSignals {
                let excess = count - AnonymousSignal.maxStoredSignals
                try db.execute(sql: """
                    DELETE FROM anonymousSignals WHERE id IN (
                        SELECT id FROM anonymousSignals ORDER BY timestamp ASC LIMIT ?
                    )
                    """, arguments: [excess])
            }
        }
    }

    func fetch(id: String) async throws -> InterviewSession? {
        try await database.dbWriter.read { db in
            try InterviewSession.fetchOne(db, key: id)
        }
    }

    func fetchAll(limit: Int = 50, offset: Int = 0, includeSample: Bool = true) async throws -> [InterviewSession] {
        try await database.dbWriter.read { db in
            var query = InterviewSession.order(Column("date").desc)
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.limit(limit, offset: offset).fetchAll(db)
        }
    }

    func count() async throws -> Int {
        try await database.dbWriter.read { db in
            try InterviewSession.fetchCount(db)
        }
    }

    func fetchByType(_ type: InterviewType) async throws -> [InterviewSession] {
        try await database.dbWriter.read { db in
            try InterviewSession
                .filter(Column("interviewType") == type.rawValue)
                .order(Column("date").desc)
                .fetchAll(db)
        }
    }

    /// Lifetime average score. Analytics, so callers that show the user's
    /// own performance pass `includeSample: false`.
    func averageScore(includeSample: Bool = true) async throws -> Double? {
        try await database.dbWriter.read { db in
            try Double.fetchOne(
                db,
                sql: includeSample
                    ? "SELECT AVG(overallScore) FROM interviewSessions"
                    : "SELECT AVG(overallScore) FROM interviewSessions WHERE isSample = 0"
            )
        }
    }

    func countRecent(days: Int = 7) async throws -> Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        let cutoffStr = CachedFormatters.iso8601.string(from: cutoff)
        return try await database.dbWriter.read { db in
            try InterviewSession
                .filter(Column("date") >= cutoffStr)
                .fetchCount(db)
        }
    }

    func delete(id: String) async throws {
        _ = try await database.dbWriter.write { db in
            try InterviewSession.deleteOne(db, key: id)
        }
    }
}
