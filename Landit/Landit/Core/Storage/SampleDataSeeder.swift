import Foundation
import GRDB

/// Constants shared by everything that seeds, filters or removes the
/// fictional "Start with sample data" rows (KIN-18).
///
/// Sample rows carry `isSample = 1` in the five marked tables (migration v15).
/// The flag is deliberately not part of the Codable models: exports keep
/// their shape, and GRDB `save()`/`update()` only write encoded columns, so
/// the flag survives user edits.
enum SampleData {
    /// The one shared read predicate: real (non-sample) rows only.
    static let realOnly: SQLExpression = Column("isSample") == false

    /// Tables that carry the `isSample` column, children first.
    static let tables = ["prepNotes", "interviewSessions", "offers", "contacts", "applications"]

    static let applicationIDs = (1...6).map { "sample-app-\($0)" }
    static let contactIDs = ["sample-contact-1", "sample-contact-2"]
    static let offerIDs = ["sample-offer-1"]
    static let sessionIDs = ["sample-session-1"]
    static let noteIDs = ["sample-note-1"]

    /// Fictional companies, one per sample application, in `applicationIDs`
    /// order. Long and unusual on purpose: `CalendarScanner` matches event
    /// titles by lowercase substring, so short or generic names could match
    /// a real calendar event.
    static let companyNames = [
        "Quillfeather Analytics Cooperative",
        "Brambleton Orbital Logistics",
        "Saltmarsh & Vane Robotics",
        "Corvid Lantern Health Systems",
        "Pemberline Tidewater Labs",
        "Ostrowick Fieldglass Software",
    ]

    /// Fictional contact names, in `contactIDs` order.
    static let contactNames = ["Marisol Thistlewood", "Dorian Quellbrook"]

    /// Every user-visible fictional string. Tests assert against this list,
    /// never against copied literals.
    static var allMarkerStrings: [String] { companyNames + contactNames }

    /// ID-based check for contexts that only hold a decoded model.
    static func isSampleSessionID(_ id: String) -> Bool { sessionIDs.contains(id) }
    static func isSampleOfferID(_ id: String) -> Bool { offerIDs.contains(id) }

    /// `UserDefaults` key for the dismissed Dashboard banner. Shared by the
    /// banner's `@AppStorage` and the onboarding seed helper, which clears it
    /// after a fresh seed so the banner shows again.
    static let bannerDismissedKey = "landit.sampleData.bannerDismissed"
}

extension Notification.Name {
    /// Posted after sample data is removed so live views can reload.
    static let landitSampleDataRemoved = Notification.Name("landitSampleDataRemoved")
}

enum SampleDataSeeder {
    /// Tables whose rows soft-link to applications without a foreign key.
    /// Rows pointing at sample applications are deleted on removal (see
    /// `remove(_:)` for why this is an exception to the v14 note).
    static let ledgerTables = [
        "applicationFieldAudit", "applicationPackets",
        "applicationExecutionAttempts", "followUpAttempts",
    ]

    /// Tables that, when non-empty, mean the user already has data and the
    /// seeder must not run.
    private static let guardTables = ["applications", "contacts", "offers", "interviewSessions"]

    // MARK: - Seeding

    /// Inserts the sample rows inside the caller's transaction. Returns
    /// `false` (and writes nothing) if the user already has data.
    ///
    /// Inserts records directly rather than through the stores:
    /// `SessionStore.save` writes a benchmark signal, and
    /// `ApplicationStore.save` rewrites `followUpDate`. Every date is produced
    /// by `CachedFormatters.iso8601`, because follow-up, ghost and overdue
    /// queries compare these strings lexicographically.
    @discardableResult
    static func seed(_ db: Database, now: Date) throws -> Bool {
        for table in guardTables {
            if try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(table))") == true {
                return false
            }
        }

        for app in applications(now: now) { try app.insert(db) }
        for contact in contacts(now: now) { try contact.insert(db) }
        for offer in offers(now: now) { try offer.insert(db) }
        for session in sessions(now: now) { try session.insert(db) }
        for note in notes(now: now) { try note.insert(db) }

        try mark(db, table: "applications", ids: SampleData.applicationIDs)
        try mark(db, table: "contacts", ids: SampleData.contactIDs)
        try mark(db, table: "offers", ids: SampleData.offerIDs)
        try mark(db, table: "interviewSessions", ids: SampleData.sessionIDs)
        try mark(db, table: "prepNotes", ids: SampleData.noteIDs)
        return true
    }

    @discardableResult
    static func seed(into database: AppDatabase, now: Date = Date()) async throws -> Bool {
        try await database.dbWriter.write { db in
            try seed(db, now: now)
        }
    }

    // MARK: - Removal

    /// Deletes every sample row in one transaction. Returns the number of
    /// rows deleted across all tables.
    ///
    /// Real rows the user linked to sample data survive:
    /// - offers and sessions are unlinked by `ON DELETE SET NULL`;
    /// - documents and prep notes are unlinked to `''` (the existing "no
    ///   application" value; `PrepNote.applicationId` is a non-optional
    ///   `String`, so NULL would break decoding of the whole table).
    ///
    /// Ledger rows (field audit, packets, executions, follow-up attempts) on
    /// sample applications are deleted. This is a deliberate, scoped
    /// exception to the v14 design note that keeps audit history when an
    /// application is deleted: that note protects history about real jobs,
    /// while these rows describe operations on fictional jobs. Keeping them
    /// would also collide with `idx_application_packets_app_version` when
    /// the fixed sample IDs are seeded again. Rows for real applications are
    /// never touched. See .planning/sample-data.plan.md, "Removal".
    @discardableResult
    static func remove(_ db: Database) throws -> Int {
        let ids = try String.fetchAll(db, sql: "SELECT id FROM applications WHERE isSample = 1")
        var deleted = 0

        if !ids.isEmpty {
            let placeholders = databaseQuestionMarks(count: ids.count)
            let arguments = StatementArguments(ids)
            for table in ledgerTables {
                try db.execute(
                    sql: "DELETE FROM \(table) WHERE applicationId IN (\(placeholders))",
                    arguments: arguments
                )
                deleted += db.changesCount
            }
            try db.execute(
                sql: "UPDATE documents SET applicationId = '' WHERE applicationId IN (\(placeholders))",
                arguments: arguments
            )
            try db.execute(
                sql: "UPDATE prepNotes SET applicationId = '' WHERE isSample = 0 AND applicationId IN (\(placeholders))",
                arguments: arguments
            )
        }

        for table in SampleData.tables {
            try db.execute(sql: "DELETE FROM \(table) WHERE isSample = 1")
            deleted += db.changesCount
        }
        return deleted
    }

    @discardableResult
    static func remove(from database: AppDatabase) async throws -> Int {
        try await database.dbWriter.write { db in
            try remove(db)
        }
    }

    // MARK: - Queries

    /// Number of sample rows across all five marked tables.
    static func sampleRowCount(_ db: Database) throws -> Int {
        var total = 0
        for table in SampleData.tables {
            total += try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table) WHERE isSample = 1") ?? 0
        }
        return total
    }

    static func sampleRowCount(_ database: AppDatabase) async throws -> Int {
        try await database.dbWriter.read { db in
            try sampleRowCount(db)
        }
    }

    static func hasSampleData(_ database: AppDatabase) async throws -> Bool {
        try await sampleRowCount(database) > 0
    }

    // MARK: - Fixtures

    private static func mark(_ db: Database, table: String, ids: [String]) throws {
        try db.execute(
            sql: "UPDATE \(table) SET isSample = 1 WHERE id IN (\(databaseQuestionMarks(count: ids.count)))",
            arguments: StatementArguments(ids)
        )
    }

    /// `now` shifted by whole days, formatted with the shared ISO-8601 formatter.
    static func stamp(_ now: Date, days: Int) -> String {
        CachedFormatters.iso8601.string(from: now.addingTimeInterval(TimeInterval(days) * 86_400))
    }

    private struct AppSpec {
        let title: String
        let status: ApplicationStatus
        let score: Int
        let discoveredDaysAgo: Int
        let appliedDaysAgo: Int?
        let followUpDaysAgo: Int?
        let location: String
        let salary: (Int, Int)
    }

    private static let appSpecs: [AppSpec] = [
        AppSpec(title: "Senior iOS Engineer", status: .matched, score: 88,
                discoveredDaysAgo: 2, appliedDaysAgo: nil, followUpDaysAgo: nil,
                location: "Remote", salary: (165_000, 195_000)),
        AppSpec(title: "Mobile Platform Engineer", status: .applied, score: 81,
                discoveredDaysAgo: 11, appliedDaysAgo: 9, followUpDaysAgo: 2,
                location: "Seattle, WA", salary: (150_000, 185_000)),
        AppSpec(title: "Staff Software Engineer, Apps", status: .applied, score: 76,
                discoveredDaysAgo: 12, appliedDaysAgo: 10, followUpDaysAgo: 3,
                location: "Austin, TX", salary: (175_000, 215_000)),
        AppSpec(title: "Senior Software Engineer", status: .interviewing, score: 84,
                discoveredDaysAgo: 15, appliedDaysAgo: 12, followUpDaysAgo: nil,
                location: "New York, NY", salary: (170_000, 205_000)),
        AppSpec(title: "Lead iOS Developer", status: .offer, score: 90,
                discoveredDaysAgo: 16, appliedDaysAgo: 13, followUpDaysAgo: nil,
                location: "San Francisco, CA", salary: (180_000, 220_000)),
        AppSpec(title: "Senior Swift Engineer", status: .rejected, score: 68,
                discoveredDaysAgo: 16, appliedDaysAgo: 13, followUpDaysAgo: nil,
                location: "Denver, CO", salary: (145_000, 175_000)),
    ]

    static func applications(now: Date) -> [Application] {
        zip(SampleData.applicationIDs, zip(SampleData.companyNames, appSpecs)).map { id, pair in
            let (company, spec) = pair
            var app = Application.new(
                id: id,
                title: spec.title,
                company: company,
                platform: "sample",
                url: "https://example.com/jobs/\(id)",
                location: spec.location,
                description: "Sample job posting. \(company) is a fictional company created so you can explore Landit."
            )
            app.discoveredAt = stamp(now, days: -spec.discoveredDaysAgo)
            app.status = spec.status.rawValue
            app.matchScore = spec.score
            app.reasoning = "Sample match: strong overlap with Swift, SwiftUI and shipping consumer apps."
            app.skillOverlap = #"["Swift","SwiftUI","Concurrency"]"#
            app.missingSkills = #"["Kotlin"]"#
            app.appliedAt = spec.appliedDaysAgo.map { stamp(now, days: -$0) }
            app.followUpDate = spec.followUpDaysAgo.map { stamp(now, days: -$0) }
            app.lastActivity = stamp(now, days: -(spec.appliedDaysAgo ?? spec.discoveredDaysAgo))
            app.salaryMin = spec.salary.0
            app.salaryMax = spec.salary.1
            app.source = "sample"
            app.updatedAt = stamp(now, days: 0)
            return app
        }
    }

    static func contacts(now: Date) -> [Contact] {
        // Contacts work at the interviewing (app-4) and offer (app-5) companies.
        let companies = [SampleData.companyNames[3], SampleData.companyNames[4]]
        let roles = ["Engineering Manager", "Senior Recruiter"]
        return SampleData.contactIDs.indices.map { i in
            Contact(
                id: SampleData.contactIDs[i],
                name: SampleData.contactNames[i],
                company: companies[i],
                role: roles[i],
                linkedinUrl: nil,
                email: "contact\(i + 1)@example.com",
                phone: nil,
                connectionStatus: ConnectionStatus.connected.rawValue,
                notes: "Sample contact.",
                lastContacted: stamp(now, days: -(4 + i)),
                createdAt: stamp(now, days: -(10 + i)),
                referredBy: nil,
                referralStatus: "none",
                updatedAt: stamp(now, days: 0),
                thumbnailUrl: ""
            )
        }
    }

    static func offers(now: Date) -> [Offer] {
        [
            Offer(
                id: SampleData.offerIDs[0],
                applicationId: SampleData.applicationIDs[4],
                company: SampleData.companyNames[4],
                baseSalary: 192_000,
                equityValue: 240_000,
                equityVestingYears: 4,
                signingBonus: 20_000,
                annualBonusPct: 10,
                remotePolicy: "hybrid",
                ptoDays: 20,
                benefitsNotes: "Sample offer: health, dental, 401(k) match.",
                offerDate: stamp(now, days: -2),
                deadline: stamp(now, days: 7),
                status: OfferStatus.pending.rawValue,
                notes: "",
                createdAt: stamp(now, days: -2),
                updatedAt: stamp(now, days: 0)
            ),
        ]
    }

    static func sessions(now: Date) -> [InterviewSession] {
        let categories = [
            CategoryScore(category: "Technical", score: 82, feedback: "Clear explanation of the app architecture and its trade-offs."),
            CategoryScore(category: "Communication", score: 80, feedback: "Structured answers using situation, task, action, result."),
            CategoryScore(category: "Problem Solving", score: 74, feedback: "Good debugging story; quantify the impact next time."),
            CategoryScore(category: "Cultural Fit", score: 76, feedback: "Showed ownership and curiosity."),
        ]
        let answers = [
            SuggestedAnswer(
                question: "Tell me about a time you shipped under a tight deadline.",
                userAnswer: "We cut scope and shipped the core flow first.",
                betterAnswer: "Name the deadline, what you cut and why, and the measurable result."
            ),
        ]
        let transcript = [
            TranscriptEntry(role: "model", text: "Tell me about a time you shipped under a tight deadline.", timestamp: 0),
            TranscriptEntry(role: "user", text: "We cut scope and shipped the core flow first.", timestamp: 12),
        ]
        return [
            InterviewSession(
                id: SampleData.sessionIDs[0],
                date: stamp(now, days: -5),
                durationSeconds: 1500,
                interviewType: InterviewType.behavioral.rawValue,
                difficulty: DifficultyLevel.senior.rawValue,
                language: "English",
                overallScore: 78,
                categoryScores: encodeJSON(categories),
                strengths: encodeJSON(["Structured answers", "Concrete technical detail"]),
                weaknesses: encodeJSON(["Quantify outcomes"]),
                suggestedAnswers: encodeJSON(answers),
                summary: "Sample session: a solid behavioral interview. Lead with measurable outcomes to push the score higher.",
                transcript: encodeJSON(transcript),
                recordingPath: nil,
                jobDescription: "",
                resumeContext: "",
                templateId: nil,
                applicationId: SampleData.applicationIDs[3],
                aiProvider: "sample",
                aiModel: "sample",
                mode: InterviewMode.text.rawValue,
                updatedAt: stamp(now, days: -5)
            ),
        ]
    }

    static func notes(now: Date) -> [PrepNote] {
        [
            PrepNote(
                id: SampleData.noteIDs[0],
                applicationId: SampleData.applicationIDs[3],
                noteType: PrepNoteType.research.rawValue,
                content: """
                    Interview prep: \(SampleData.companyNames[3])

                    Sample note. Research the team's recent launches, prepare two stories about shipping under pressure, and ask about on-call expectations.
                    """,
                createdAt: stamp(now, days: -4),
                updatedAt: stamp(now, days: -4)
            ),
        ]
    }

    private static func encodeJSON<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}
