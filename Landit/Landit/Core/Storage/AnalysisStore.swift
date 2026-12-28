import Foundation
import GRDB

/// Persisted AI analysis result — lives in the `analysisResults` table.
struct AnalysisRecord: Codable, Sendable, Identifiable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "analysisResults"

    var id: String
    var analysisType: String      // resume, resumeFit, contract, linkedin, coverLetterScore
    var documentId: String        // ties result to a specific resume/document
    var resultJSON: String        // full Codable result serialized as JSON
    var score: Int?               // top-level score for quick display / history
    var aiProvider: String
    var aiModel: String
    var version: Int              // auto-incremented per (type, documentId)
    var createdAt: String
}

/// CRUD operations for AI analysis results.
actor AnalysisStore {
    private let database: AppDatabase

    init(database: AppDatabase = .shared) {
        self.database = database
    }

    // MARK: - Save

    /// Save an analysis result. Automatically computes the next version number.
    func save<T: Codable & Sendable>(
        type analysisType: String,
        documentId: String,
        result: T,
        score: Int?,
        aiProvider: String = "",
        aiModel: String = ""
    ) async throws {
        let encoder = JSONEncoder()
        let jsonData = try encoder.encode(result)
        let jsonString = String(data: jsonData, encoding: .utf8) ?? "{}"

        let id = UUID().uuidString
        let createdAt = CachedFormatters.iso8601.string(from: Date())

        try await database.dbWriter.write { db in
            let current = try Int.fetchOne(db, sql: """
                SELECT MAX(version) FROM analysisResults
                WHERE analysisType = ? AND documentId = ?
                """, arguments: [analysisType, documentId]) ?? 0

            let record = AnalysisRecord(
                id: id,
                analysisType: analysisType,
                documentId: documentId,
                resultJSON: jsonString,
                score: score,
                aiProvider: aiProvider,
                aiModel: aiModel,
                version: current + 1,
                createdAt: createdAt
            )
            try record.insert(db)
        }
    }

    // MARK: - Fetch

    /// Fetch the latest analysis result for a given type and document.
    func fetchLatest<T: Codable>(type analysisType: String, documentId: String, as: T.Type) async -> (result: T, record: AnalysisRecord)? {
        guard let record = try? await database.dbWriter.read({ db in
            try AnalysisRecord
                .filter(Column("analysisType") == analysisType && Column("documentId") == documentId)
                .order(Column("version").desc)
                .fetchOne(db)
        }) else { return nil }

        guard let data = record.resultJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(T.self, from: data) else { return nil }

        return (decoded, record)
    }

    /// Fetch all versions for a type+document, newest first — for history/comparison.
    func fetchHistory(type analysisType: String, documentId: String) async -> [AnalysisRecord] {
        (try? await database.dbWriter.read { db in
            try AnalysisRecord
                .filter(Column("analysisType") == analysisType && Column("documentId") == documentId)
                .order(Column("version").desc)
                .fetchAll(db)
        }) ?? []
    }

    /// Fetch the two most recent records for delta display (current vs previous).
    func fetchLastTwo(type analysisType: String, documentId: String) async -> (current: AnalysisRecord, previous: AnalysisRecord?)? {
        let records = await fetchHistory(type: analysisType, documentId: documentId)
        guard let current = records.first else { return nil }
        let previous = records.count > 1 ? records[1] : nil
        return (current, previous)
    }

    /// Delete a specific analysis record.
    func delete(id: String) async throws {
        try await database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM analysisResults WHERE id = ?", arguments: [id])
        }
    }

    /// Delete all analysis records for a document (e.g., when deleting a resume).
    func deleteAll(documentId: String) async throws {
        try await database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM analysisResults WHERE documentId = ?", arguments: [documentId])
        }
    }
}
