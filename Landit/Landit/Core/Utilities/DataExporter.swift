import Foundation
import GRDB

actor DataExporter {
    private let db: AppDatabase

    init(db: AppDatabase) {
        self.db = db
    }

    struct ExportBundle: Codable {
        var applications: [Application]
        var contacts: [Contact]
        var offers: [Offer]
        var sessions: [InterviewSession]
        var exportDate: String
        var version: String = "1.0"

        var recordCount: Int { applications.count + contacts.count + offers.count + sessions.count }
    }

    func exportJSON() async throws -> Data {
        try await prepareJSONExport().data
    }

    func prepareJSONExport() async throws -> (data: Data, exceedsImportLimit: Bool) {
        // Read one consistent snapshot. List-view page sizes must never truncate an export.
        let bundle = try await db.dbWriter.read { connection in
            Self.nullDanglingLinks(ExportBundle(
                applications: try Application.filter(SampleData.realOnly)
                    .filter(Column("platform") != "himalayas")
                    .order(Column("discoveredAt").desc).fetchAll(connection),
                contacts: try Contact.filter(SampleData.realOnly)
                    .order(Column("name").asc).fetchAll(connection),
                offers: try Offer.filter(SampleData.realOnly)
                    .order(Column("createdAt").desc).fetchAll(connection),
                sessions: try InterviewSession.filter(SampleData.realOnly)
                    .order(Column("date").desc).fetchAll(connection),
                exportDate: CachedFormatters.iso8601.string(from: Date())
            ))
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try encoder.encode(bundle), bundle.recordCount > Self.maxImportRecords)
    }

    /// Clears links that point at records left out of the bundle (today:
    /// sample rows). `importJSON` rejects an offer or session whose
    /// application is missing, and `contacts.referredBy` is a real foreign
    /// key, so a dangling link would abort the whole restore. Any future
    /// link column belongs here too.
    static func nullDanglingLinks(_ bundle: ExportBundle) -> ExportBundle {
        var result = bundle
        let applicationIDs = Set(bundle.applications.map(\.id))
        let contactIDs = Set(bundle.contacts.map(\.id))
        for index in result.offers.indices {
            if let id = result.offers[index].applicationId, !applicationIDs.contains(id) {
                result.offers[index].applicationId = nil
            }
        }
        for index in result.sessions.indices {
            if let id = result.sessions[index].applicationId, !applicationIDs.contains(id) {
                result.sessions[index].applicationId = nil
            }
        }
        for index in result.contacts.indices {
            if let id = result.contacts[index].referredBy, !contactIDs.contains(id) {
                result.contacts[index].referredBy = nil
            }
        }
        return result
    }

    func exportCSV() async throws -> Data {
        try await db.dbWriter.read { connection in
            // Only fetch the columns that actually appear in the spreadsheet.
            let rows = try Row.fetchCursor(connection, sql: """
                SELECT id, title, company, platform, status, CAST(matchScore AS TEXT),
                       location, discoveredAt, appliedAt
                FROM applications WHERE isSample = 0 AND platform != 'himalayas' ORDER BY discoveredAt DESC
                """)
            var csv = "id,title,company,platform,status,score,location,discoveredAt,appliedAt\n"
            while let row = try rows.next() {
                let fields = (0..<row.count).map { index -> String in
                    let value: String? = row[index]
                    return Self.csvField(value ?? "")
                }
                csv += fields.joined(separator: ",") + "\n"
            }
            return Data(csv.utf8)
        }
    }

    /// Quoting alone doesn't stop spreadsheet formula evaluation. Only the
    /// spreadsheet representation gains a tab. JSON and SQLite stay unchanged.
    private static func csvField(_ value: String) -> String {
        let first = value.first { !$0.isWhitespace && $0 != "\u{FEFF}" }
        let formula = first.map { "=+-@＝＋－＠".contains($0) } ?? false
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(formula ? "\t" : "")\(escaped)\""
    }

    static let maxImportRecords = 5000
    private static let maxFieldLength = 50_000

    enum ImportError: Error, LocalizedError, Equatable, Sendable {
        case tooManyRecords(Int)
        case invalidRecord(collection: String, index: Int, reason: String)
        case duplicateID(collection: String, id: String)
        case missingApplicationReference(collection: String, index: Int, id: String)

        var errorDescription: String? {
            switch self {
            case let .tooManyRecords(count):
                return "Import contains \(count) records; the maximum is \(DataExporter.maxImportRecords)."
            case let .invalidRecord(collection, index, reason):
                return "Invalid \(collection) record at index \(index): \(reason)"
            case let .duplicateID(collection, id):
                return "Import contains duplicate \(collection) ID \"\(id)\"."
            case let .missingApplicationReference(collection, index, id):
                return "Invalid \(collection) record at index \(index): application \"\(id)\" does not exist."
            }
        }
    }

    func importJSON(_ data: Data) async throws -> Int {
        let decoder = JSONDecoder()
        let bundle = try decoder.decode(ExportBundle.self, from: data)

        let totalRecords = bundle.recordCount
        guard totalRecords <= Self.maxImportRecords else {
            throw ImportError.tooManyRecords(totalRecords)
        }

        // Decode and validate the entire payload before opening a write
        // transaction. Invalid records must never result in a partial import.
        try validate(bundle)

        // A single GRDB write is transactional. All model writes, including
        // the benchmark signal generated by SessionStore.save, happen inside
        // this closure so any constraint failure rolls the entire import back.
        return try await db.dbWriter.write { database in
            let importedApplicationIDs = Set(bundle.applications.map(\.id))
            let existingApplicationIDs = try Set(
                bundle.applications.compactMap { application in
                    try Application.fetchOne(database, key: application.id)?.id
                }
            )
            let availableApplicationIDs = importedApplicationIDs.union(existingApplicationIDs)

            // Validate foreign-key references before the first insert. This
            // keeps expected user errors out of the mutation phase while the
            // transaction remains the final rollback guarantee.
            for (index, offer) in bundle.offers.enumerated() {
                if let applicationID = Self.normalizedOptional(offer.applicationId),
                   !availableApplicationIDs.contains(applicationID) {
                    throw ImportError.missingApplicationReference(
                        collection: "offer",
                        index: index,
                        id: applicationID
                    )
                }
            }
            for (index, session) in bundle.sessions.enumerated() {
                if let applicationID = Self.normalizedOptional(session.applicationId),
                   !availableApplicationIDs.contains(applicationID) {
                    throw ImportError.missingApplicationReference(
                        collection: "session",
                        index: index,
                        id: applicationID
                    )
                }
            }

            let importDate = CachedFormatters.iso8601.string(from: Date())
            var imported = 0

            // Preserve the old behavior for applications: existing IDs are
            // skipped, while new applications are inserted.
            for application in bundle.applications {
                guard !existingApplicationIDs.contains(application.id) else { continue }
                var mutable = application
                mutable.updatedAt = importDate
                if mutable.followUpDate == nil,
                   mutable.status == ApplicationStatus.applied.rawValue,
                   let appliedAt = mutable.appliedAt,
                   let appliedDate = CachedFormatters.iso8601.date(from: appliedAt),
                   let next = Calendar.current.date(byAdding: .day, value: 7, to: appliedDate) {
                    mutable.followUpDate = CachedFormatters.iso8601.string(from: next)
                }
                try mutable.save(database)
                imported += 1
            }

            // Contacts are exported alphabetically. A referrer may appear later
            // or refer back to this contact. Save every row before linking them.
            // Keep both passes in this transaction so a missing ID rolls it back.
            for contact in bundle.contacts {
                var mutable = contact
                mutable.referredBy = nil
                mutable.updatedAt = importDate
                try mutable.save(database)
                imported += 1
            }
            for contact in bundle.contacts {
                guard let referrer = contact.referredBy else { continue }
                try database.execute(
                    sql: "UPDATE contacts SET referredBy = ? WHERE id = ?",
                    arguments: [referrer, contact.id]
                )
            }

            for offer in bundle.offers {
                var mutable = offer
                mutable.applicationId = Self.normalizedOptional(mutable.applicationId)
                mutable.company = Self.normalizedOptional(mutable.company)
                mutable.updatedAt = importDate
                try mutable.save(database)
                imported += 1
            }

            for session in bundle.sessions {
                var mutable = session
                mutable.updatedAt = importDate
                try mutable.save(database)
                if mutable.overallScore > 0 {
                    let signal = AnonymousSignal.from(completedSession: mutable)
                    try signal.save(database)
                    let count = try AnonymousSignal.fetchCount(database)
                    if count > AnonymousSignal.maxStoredSignals {
                        let excess = count - AnonymousSignal.maxStoredSignals
                        try database.execute(sql: """
                            DELETE FROM anonymousSignals WHERE id IN (
                                SELECT id FROM anonymousSignals ORDER BY timestamp ASC LIMIT ?
                            )
                            """, arguments: [excess])
                    }
                }
                imported += 1
            }

            return imported
        }
    }

    private func validate(_ bundle: ExportBundle) throws {
        try validateIDs(bundle.applications.map(\.id), collection: "application")
        try validateIDs(bundle.contacts.map(\.id), collection: "contact")
        try validateIDs(bundle.offers.map(\.id), collection: "offer")
        try validateIDs(bundle.sessions.map(\.id), collection: "session")

        for (index, application) in bundle.applications.enumerated() {
            try validateFields([
                ("id", application.id), ("title", application.title),
                ("company", application.company), ("platform", application.platform),
                ("url", application.url), ("applyUrl", application.applyUrl),
                ("location", application.location), ("description", application.description),
                ("department", application.department), ("reasoning", application.reasoning),
                ("coverLetter", application.coverLetter), ("skillOverlap", application.skillOverlap),
                ("missingSkills", application.missingSkills), ("redFlags", application.redFlags),
                ("improveMatch", application.improveMatch), ("status", application.status),
                ("appliedAt", application.appliedAt), ("discoveredAt", application.discoveredAt),
                ("lastActivity", application.lastActivity), ("followUpDate", application.followUpDate),
                ("datePosted", application.datePosted), ("source", application.source),
                ("notes", application.notes), ("tags", application.tags),
                ("tailoredResume", application.tailoredResume), ("metadata", application.metadata),
                ("updatedAt", application.updatedAt)
            ], collection: "application", index: index)
        }

        for (index, contact) in bundle.contacts.enumerated() {
            try validateFields([
                ("id", contact.id), ("name", contact.name), ("company", contact.company),
                ("role", contact.role), ("linkedinUrl", contact.linkedinUrl),
                ("email", contact.email), ("phone", contact.phone),
                ("connectionStatus", contact.connectionStatus), ("notes", contact.notes),
                ("lastContacted", contact.lastContacted), ("createdAt", contact.createdAt),
                ("referredBy", contact.referredBy), ("referralStatus", contact.referralStatus),
                ("updatedAt", contact.updatedAt), ("thumbnailUrl", contact.thumbnailUrl)
            ], collection: "contact", index: index)
        }

        for (index, offer) in bundle.offers.enumerated() {
            try validateFields([
                ("id", offer.id), ("applicationId", offer.applicationId),
                ("company", offer.company), ("remotePolicy", offer.remotePolicy),
                ("benefitsNotes", offer.benefitsNotes), ("offerDate", offer.offerDate),
                ("deadline", offer.deadline), ("status", offer.status),
                ("notes", offer.notes), ("createdAt", offer.createdAt), ("updatedAt", offer.updatedAt)
            ], collection: "offer", index: index)
        }

        for (index, session) in bundle.sessions.enumerated() {
            try validateFields([
                ("id", session.id), ("date", session.date), ("interviewType", session.interviewType),
                ("difficulty", session.difficulty), ("language", session.language),
                ("categoryScores", session.categoryScores), ("strengths", session.strengths),
                ("weaknesses", session.weaknesses), ("suggestedAnswers", session.suggestedAnswers),
                ("summary", session.summary), ("transcript", session.transcript),
                ("recordingPath", session.recordingPath), ("jobDescription", session.jobDescription),
                ("resumeContext", session.resumeContext), ("templateId", session.templateId),
                ("applicationId", session.applicationId), ("aiProvider", session.aiProvider),
                ("aiModel", session.aiModel), ("mode", session.mode), ("updatedAt", session.updatedAt)
            ], collection: "session", index: index)
        }
    }

    private func validateIDs(_ ids: [String], collection: String) throws {
        var seen = Set<String>()
        for id in ids {
            let normalized = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else {
                throw ImportError.invalidRecord(collection: collection, index: -1, reason: "id must not be empty")
            }
            guard seen.insert(normalized).inserted else {
                throw ImportError.duplicateID(collection: collection, id: normalized)
            }
        }
    }

    private func validateFields(
        _ fields: [(name: String, value: String?)],
        collection: String,
        index: Int
    ) throws {
        for field in fields {
            guard let value = field.value, value.count > Self.maxFieldLength else { continue }
            throw ImportError.invalidRecord(
                collection: collection,
                index: index,
                reason: "\(field.name) exceeds \(Self.maxFieldLength) characters"
            )
        }
    }

    private nonisolated static func normalizedOptional(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : value
    }
}
