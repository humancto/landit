import Foundation
import Testing
import GRDB
@testable import Landit

/// Sample data mode (KIN-18): seeding, removal and the migration guard.
enum SampleFixture {
    /// Fixed clock slightly in the past so "overdue" comparisons against the
    /// wall clock stay true for code that still reads `Date()`.
    static let now = Date().addingTimeInterval(-60)

    static func seeded() async throws -> AppDatabase {
        let db = try AppDatabase.makeEmpty()
        let seeded = try await SampleDataSeeder.seed(into: db, now: now)
        #expect(seeded)
        return db
    }

    static func count(_ db: AppDatabase, _ sql: String, _ arguments: StatementArguments = []) async throws -> Int {
        try await db.dbWriter.read { try Int.fetchOne($0, sql: sql, arguments: arguments) ?? -1 }
    }

    static func flaggedCounts(_ db: AppDatabase) async throws -> [String: Int] {
        try await db.dbWriter.read { db in
            var counts: [String: Int] = [:]
            for table in SampleData.tables {
                counts[table] = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table) WHERE isSample = 1")
            }
            return counts
        }
    }

    static let expectedFlagged = [
        "applications": 6, "contacts": 2, "offers": 1, "interviewSessions": 1, "prepNotes": 1,
    ]

    static func realApplication(id: String = "real-app-1", company: String = "Realcorp Industries") -> Application {
        var app = Application.new(id: id, title: "Engineer", company: company, platform: "test")
        app.matchScore = 70
        return app
    }

    static func insert(_ db: AppDatabase, _ sql: String, _ arguments: StatementArguments = []) async throws {
        try await db.dbWriter.write { try $0.execute(sql: sql, arguments: arguments) }
    }
}

@Suite("Sample data seeding and removal")
struct SampleDataTests {
    @Test func seedCreatesExpectedRows() async throws {
        let db = try AppDatabase.makeEmpty()
        let streakBefore = try await db.dbWriter.read { try Row.fetchAll($0, sql: "SELECT * FROM streakData") }
        let seeded = try await SampleDataSeeder.seed(into: db, now: SampleFixture.now)
        #expect(seeded)

        #expect(try await SampleFixture.flaggedCounts(db) == SampleFixture.expectedFlagged)

        let statuses = try await db.dbWriter.read { db in
            try [String: String](uniqueKeysWithValues: Row.fetchAll(db, sql: "SELECT id, status FROM applications").map {
                ($0["id"] as String, $0["status"] as String)
            })
        }
        #expect(statuses == [
            "sample-app-1": "matched", "sample-app-2": "applied", "sample-app-3": "applied",
            "sample-app-4": "interviewing", "sample-app-5": "offer", "sample-app-6": "rejected",
        ])

        let appStore = ApplicationStore(database: db)
        let overdue = try await FollowUpManager(store: appStore).getOverdue()
        #expect(Set(overdue.map(\.id)) == ["sample-app-2", "sample-app-3"])
        #expect(try await appStore.countUnscored() == 0)
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM anonymousSignals") == 0)
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM followUpAttempts") == 0)
        let streakAfter = try await db.dbWriter.read { try Row.fetchAll($0, sql: "SELECT * FROM streakData") }
        #expect(streakAfter == streakBefore)

        // Decoding through the stores proves every NOT NULL column and JSON shape.
        let sessions = try await SessionStore(database: db).fetchAll()
        #expect(sessions.map(\.id) == SampleData.sessionIDs)
        let session = try #require(sessions.first)
        #expect(session.mode == InterviewMode.text.rawValue)
        #expect(session.overallScore == 78)
        #expect(session.applicationId == "sample-app-4")
        let categories = try JSONDecoder().decode([CategoryScore].self, from: Data(session.categoryScores.utf8))
        #expect(categories.count == 4)
        _ = try JSONDecoder().decode([String].self, from: Data(session.strengths.utf8))
        _ = try JSONDecoder().decode([SuggestedAnswer].self, from: Data(session.suggestedAnswers.utf8))
        _ = try JSONDecoder().decode([TranscriptEntry].self, from: Data(session.transcript.utf8))

        #expect(try await PrepNoteStore(database: db).fetchAll().map(\.id) == SampleData.noteIDs)
        #expect(Set(try await ContactStore(database: db).fetchAll().map(\.id)) == Set(SampleData.contactIDs))
        let offers = try await OfferStore(database: db).fetchAll()
        #expect(offers.map(\.id) == SampleData.offerIDs)
        #expect(offers.first?.applicationId == "sample-app-5")
    }

    @Test func seedIsDeterministic() async throws {
        let now = SampleFixture.now
        let db = try await SampleFixture.seeded()
        func day(_ n: Int) -> String { CachedFormatters.iso8601.string(from: now.addingTimeInterval(TimeInterval(n) * 86_400)) }

        let rows = try await db.dbWriter.read { db in
            try Row.fetchAll(db, sql: "SELECT id, appliedAt, followUpDate, discoveredAt FROM applications ORDER BY id")
        }
        #expect(rows.map { $0["id"] as String } == SampleData.applicationIDs)
        let applied = rows.map { $0["appliedAt"] as String? }
        #expect(applied == [nil, day(-9), day(-10), day(-12), day(-13), day(-13)])
        let followUps = rows.map { $0["followUpDate"] as String? }
        #expect(followUps == [nil, day(-2), day(-3), nil, nil, nil])

        let deadline = try await db.dbWriter.read { try String.fetchOne($0, sql: "SELECT deadline FROM offers") }
        #expect(deadline == day(7))
        let sessionDate = try await db.dbWriter.read { try String.fetchOne($0, sql: "SELECT date FROM interviewSessions") }
        #expect(sessionDate == day(-5))

        // Every date column the seeder writes uses the shared ISO-8601 formatter:
        // whole seconds, Z suffix, no fractional part.
        let dates = try await db.dbWriter.read { db -> [String] in
            var all: [String] = []
            for sql in [
                "SELECT appliedAt FROM applications", "SELECT followUpDate FROM applications",
                "SELECT discoveredAt FROM applications", "SELECT lastActivity FROM applications",
                "SELECT updatedAt FROM applications",
                "SELECT createdAt FROM contacts", "SELECT lastContacted FROM contacts", "SELECT updatedAt FROM contacts",
                "SELECT offerDate FROM offers", "SELECT deadline FROM offers", "SELECT createdAt FROM offers",
                "SELECT updatedAt FROM offers",
                "SELECT date FROM interviewSessions", "SELECT updatedAt FROM interviewSessions",
                "SELECT createdAt FROM prepNotes", "SELECT updatedAt FROM prepNotes",
            ] {
                all += try String?.fetchAll(db, sql: sql).compactMap { $0 }
            }
            return all
        }
        #expect(!dates.isEmpty)
        let pattern = try Regex(#"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$"#)
        for date in dates {
            #expect(date.wholeMatch(of: pattern) != nil, "\(date) is not a CachedFormatters.iso8601 string")
        }

        // IDs are fixed.
        let ids = try await db.dbWriter.read { db in
            (try String.fetchAll(db, sql: "SELECT id FROM contacts ORDER BY id"),
             try String.fetchAll(db, sql: "SELECT id FROM offers"),
             try String.fetchAll(db, sql: "SELECT id FROM interviewSessions"),
             try String.fetchAll(db, sql: "SELECT id FROM prepNotes"))
        }
        #expect(ids.0 == SampleData.contactIDs)
        #expect(ids.1 == SampleData.offerIDs)
        #expect(ids.2 == SampleData.sessionIDs)
        #expect(ids.3 == SampleData.noteIDs)
    }

    @Test func seedSkipsWhenUserDataExists() async throws {
        let db = try AppDatabase.makeEmpty()
        try await ApplicationStore(database: db).insert(SampleFixture.realApplication())
        let seeded = try await SampleDataSeeder.seed(into: db, now: SampleFixture.now)
        #expect(!seeded)
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM applications") == 1)
        #expect(try await SampleDataSeeder.sampleRowCount(db) == 0)
        for table in ["contacts", "offers", "interviewSessions", "prepNotes"] {
            #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM \(table)") == 0)
        }
    }

    @Test func seedIsIdempotent() async throws {
        let db = try await SampleFixture.seeded()
        let again = try await SampleDataSeeder.seed(into: db, now: SampleFixture.now)
        #expect(!again)
        #expect(try await SampleFixture.flaggedCounts(db) == SampleFixture.expectedFlagged)
    }

    @Test func removeLeavesCleanDB() async throws {
        let db = try await SampleFixture.seeded()
        #expect(try await SampleDataSeeder.sampleRowCount(db) == 11)
        #expect(try await SampleDataSeeder.hasSampleData(db))

        let removed = try await SampleDataSeeder.remove(from: db)
        #expect(removed == 11)

        for table in SampleData.tables + SampleDataSeeder.ledgerTables + ["jobFreshness", "anonymousSignals", "documents"] {
            #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM \(table)") == 0, "\(table) not empty")
        }
        #expect(try await SampleDataSeeder.sampleRowCount(db) == 0)
        #expect(!(try await SampleDataSeeder.hasSampleData(db)))
        #expect(try await db.dbWriter.read { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check") }.isEmpty)
    }

    @Test func removeKeepsRealDataLinkedToSample() async throws {
        let db = try await SampleFixture.seeded()
        let real = SampleFixture.realApplication()
        try await ApplicationStore(database: db).insert(real)

        var offer = Offer.new(applicationId: "sample-app-5", company: "Realcorp Industries")
        offer.id = "real-offer"
        try await OfferStore(database: db).save(offer)
        try await SampleFixture.insert(db, """
            INSERT INTO interviewSessions (id, date, durationSeconds, interviewType, difficulty, overallScore,
                categoryScores, summary, applicationId, aiProvider, aiModel)
            VALUES ('real-session', '2026-01-01T00:00:00Z', 600, 'behavioral', 'mid', 60, '[]', 'ok', 'sample-app-5', 'x', 'y')
            """)
        try await PrepNoteStore(database: db).save(PrepNote(
            id: "real-note", applicationId: "sample-app-4", noteType: "general", content: "Mine\n\nbody"
        ))
        try await SampleFixture.insert(db, """
            INSERT INTO documents (id, applicationId, docType, filePath, fileName)
            VALUES ('real-doc', 'sample-app-4', 'resume', '/tmp/x.pdf', 'x.pdf')
            """)
        try await SampleFixture.insert(db, "INSERT INTO followUpAttempts (id, applicationId) VALUES ('att-1', 'sample-app-2')")
        for (suffix, app) in [("sample", "sample-app-2"), ("real", real.id)] {
            try await SampleFixture.insert(db, """
                INSERT INTO applicationFieldAudit (id, entityType, entityId, applicationId, fieldName, operation)
                VALUES (?, 'application', ?, ?, 'status', 'update')
                """, ["audit-\(suffix)", app, app])
            try await SampleFixture.insert(db, """
                INSERT INTO applicationPackets (id, applicationId, version) VALUES (?, ?, 1)
                """, ["packet-\(suffix)", app])
        }
        try await SampleFixture.insert(db, """
            INSERT INTO applicationExecutionAttempts (id, applicationId, packetId) VALUES ('exec-1', 'sample-app-2', 'packet-sample')
            """)

        _ = try await SampleDataSeeder.remove(from: db)

        #expect(try await ApplicationStore(database: db).fetch(id: real.id) != nil)
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM applications") == 1)
        let survivingOffer = try await OfferStore(database: db).fetch(id: "real-offer")
        #expect(survivingOffer != nil)
        #expect(survivingOffer?.applicationId == nil)
        let survivingSession = try await SessionStore(database: db).fetch(id: "real-session")
        #expect(survivingSession != nil)
        #expect(survivingSession?.applicationId == nil)
        #expect(try await SampleFixture.count(db,
            "SELECT COUNT(*) FROM prepNotes WHERE id = 'real-note' AND applicationId IS NOT NULL AND applicationId = ''") == 1)
        #expect(try await SampleFixture.count(db,
            "SELECT COUNT(*) FROM documents WHERE id = 'real-doc' AND applicationId = ''") == 1)
        for table in SampleDataSeeder.ledgerTables {
            #expect(try await SampleFixture.count(db,
                "SELECT COUNT(*) FROM \(table) WHERE applicationId = 'sample-app-2'") == 0, "\(table) kept sample rows")
        }
        // The v14 note still holds for real applications.
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM applicationFieldAudit WHERE id = 'audit-real'") == 1)
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM applicationPackets WHERE id = 'packet-real'") == 1)

        let notes = try await PrepNoteStore(database: db).fetchAll()
        #expect(notes.map(\.id) == ["real-note"])
        _ = try await ContextGraphBuilder(database: db).build()
        #expect(try await db.dbWriter.read { try Row.fetchAll($0, sql: "PRAGMA foreign_key_check") }.isEmpty)
    }

    @Test func reseedAfterRemovalHasNoStaleLedgerRows() async throws {
        let db = try await SampleFixture.seeded()
        try await SampleFixture.insert(db, "INSERT INTO applicationPackets (id, applicationId, version) VALUES ('p-old', 'sample-app-2', 1)")
        _ = try await SampleDataSeeder.remove(from: db)

        let reseeded = try await SampleDataSeeder.seed(into: db, now: SampleFixture.now)
        #expect(reseeded)
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM applicationPackets") == 0)
        try await SampleFixture.insert(db, "INSERT INTO applicationPackets (id, applicationId, version) VALUES ('p-new', 'sample-app-2', 1)")
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM applicationPackets") == 1)
    }

    @Test func removeIsAtomic() async throws {
        let db = try await SampleFixture.seeded()
        try await SampleFixture.insert(db, "INSERT INTO followUpAttempts (id, applicationId) VALUES ('att-1', 'sample-app-2')")
        try await SampleFixture.insert(db, """
            CREATE TRIGGER fail_contact_delete BEFORE DELETE ON contacts
            BEGIN SELECT RAISE(ABORT, 'injected failure'); END
            """)

        await #expect(throws: (any Error).self) {
            try await SampleDataSeeder.remove(from: db)
        }
        #expect(try await SampleFixture.flaggedCounts(db) == SampleFixture.expectedFlagged)
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM followUpAttempts") == 1)
    }
}

// MARK: - Migration chain guard

@Test func isSampleSurvivesMigrationChain() async throws {
    let dir = try MigrationFixture.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("v15.sqlite").path

    try MigrationFixture.make(at: path, upTo: "v15_sample_data_marker") { db in
        let seeded = try SampleDataSeeder.seed(db, now: SampleFixture.now)
        #expect(seeded)
    }

    // Trivially true while v15 is the last migration. A later table-rebuild
    // migration that drops `isSample` from its column list fails here.
    let queue = try DatabaseQueue(path: path, configuration: AppDatabase.makeConfiguration())
    let database = try AppDatabase(queue)
    #expect(try await SampleFixture.flaggedCounts(database) == SampleFixture.expectedFlagged)
    try queue.close()
}

// MARK: - Read filters

@Suite("Sample data read filters")
struct SampleDataReadFilterTests {
    @Test func scheduleQueriesExcludeSample() async throws {
        let now = SampleFixture.now
        let db = try await SampleFixture.seeded()
        let store = ApplicationStore(database: db)

        let manager = FollowUpManager(store: store)
        #expect(Set(try await manager.getOverdue(now: now, includeSample: true).map(\.id)) == ["sample-app-2", "sample-app-3"])
        #expect(try await manager.getOverdue(now: now, includeSample: false).isEmpty)

        let detector = GhostDetector(store: store)
        let later = now.addingTimeInterval(6 * 86_400)
        #expect(try await detector.detectGhosts(now: now, includeSample: true).isEmpty)
        #expect(Set(try await detector.detectGhosts(now: later, includeSample: true).map(\.id)) == ["sample-app-2", "sample-app-3"])
        #expect(try await detector.detectGhosts(now: later, includeSample: false).isEmpty)

        // Primary-key occupancy checks stay unfiltered by design.
        #expect(try await store.fetchExistingIds(Set(SampleData.applicationIDs)) == Set(SampleData.applicationIDs))
        #expect(try await store.isAlreadySeen("sample-app-1"))

        #expect(try await store.countOverdueFollowUps(includeSample: true) == 2)
        #expect(try await store.countOverdueFollowUps(includeSample: false) == 0)
    }

    @Test func storeReadsHonourIncludeSample() async throws {
        let db = try await SampleFixture.seeded()
        try await ApplicationStore(database: db).insert(SampleFixture.realApplication())
        let apps = ApplicationStore(database: db)
        #expect(try await apps.count() == 7)
        #expect(try await apps.count(includeSample: false) == 1)
        #expect(try await apps.count(status: .applied, includeSample: false) == 0)
        #expect(try await apps.fetchAll(includeSample: false).map(\.id) == ["real-app-1"])
        #expect(try await ContactStore(database: db).fetchAll(includeSample: false).isEmpty)
        #expect(try await OfferStore(database: db).fetchAll(includeSample: false).isEmpty)
        #expect(try await SessionStore(database: db).fetchAll(includeSample: false).isEmpty)
        #expect(try await PrepNoteStore(database: db).fetchAll(includeSample: false).isEmpty)
        #expect(try await PrepNoteStore(database: db).fetchAll().count == 1)
    }

    @Test func analyticsExcludeSample() async throws {
        let db = try await SampleFixture.seeded()
        try await SampleFixture.insert(db, """
            INSERT INTO interviewSessions (id, date, durationSeconds, interviewType, difficulty, overallScore,
                categoryScores, summary, aiProvider, aiModel)
            VALUES ('real-session', '2026-01-01T00:00:00Z', 600, 'behavioral', 'mid', 60, '[]', 'ok', 'x', 'y')
            """)
        let sessions = SessionStore(database: db)
        #expect(try await sessions.averageScore(includeSample: false) == 60)
        #expect(try await sessions.averageScore(includeSample: true) == 69)
        #expect(try await sessions.count() == 2)

        let empty = try await SampleFixture.seeded()
        #expect(try await SessionStore(database: empty).averageScore(includeSample: false) == nil)
    }
}

@Test func interviewAnalyticsExcludeSample() async throws {
    let db = try await SampleFixture.seeded()
    let summary = try await InterviewAnalytics(sessionStore: SessionStore(database: db)).computeSummary()
    #expect(summary.totalSessions == 0)
}
