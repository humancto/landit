import Foundation
import GRDB

struct AnonymousSignal: Codable, Identifiable, Sendable {
    static let maxStoredSignals = 500
    var id: String
    var timestamp: String
    var company: String
    var role: String
    var interviewType: String
    var difficulty: String
    var overallScore: Int
    var categoryScores: String  // JSON
    var durationSeconds: Int
    var resumeMatchScore: Int?
    var missingSkillCount: Int?
}

extension AnonymousSignal {
    /// Build the local benchmark record for a completed interview. The
    /// benchmark is deliberately device-local; no network or community upload
    /// is involved. Interview type is used as the stable role-like dimension
    /// because an InterviewSession does not always have a linked application.
    static func from(completedSession session: InterviewSession) -> AnonymousSignal {
        AnonymousSignal(
            id: session.id,
            timestamp: session.date,
            company: "Personal",
            role: session.interviewType,
            interviewType: session.interviewType,
            difficulty: session.difficulty,
            overallScore: session.overallScore,
            categoryScores: session.categoryScores,
            durationSeconds: session.durationSeconds,
            resumeMatchScore: nil,
            missingSkillCount: nil
        )
    }
}

extension AnonymousSignal: FetchableRecord, PersistableRecord {
    static let databaseTableName = "anonymousSignals"
}

actor SignalStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func save(_ signal: AnonymousSignal) async throws {
        try await database.dbWriter.write { db in
            try signal.save(db)

            // Auto-trim to max signals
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

    func fetchAll() async throws -> [AnonymousSignal] {
        try await database.dbWriter.read { db in
            try AnonymousSignal.order(Column("timestamp").desc).fetchAll(db)
        }
    }

    func count() async throws -> Int {
        try await database.dbWriter.read { db in
            try AnonymousSignal.fetchCount(db)
        }
    }
}
