import Foundation
import Testing
import GRDB
@testable import Landit

private func withSandboxFixture(_ body: (URL, URL, URL) throws -> Void) throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("Landit-Migration-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let old = home.appendingPathComponent("Library/Containers/com.landit.app/Data/Library/Application Support/Landit/landit.sqlite")
    let dest = home.appendingPathComponent("Library/Application Support/Landit/landit.sqlite")
    for file in [old, dest] {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    let source = try DatabasePool(path: old.path)
    try source.write { db in
        try db.execute(sql: """
            CREATE TABLE documents(filePath TEXT);
            CREATE TABLE userProfile(resumePath TEXT);
            INSERT INTO documents VALUES (?)
            """, arguments: [old.deletingLastPathComponent().appendingPathComponent("documents/test.pdf").path])
    }
    // Keep the source open in WAL mode, as it can be during an upgrade.
    defer { try? source.close() }
    try body(home, old, dest)
}

@Test func sandboxMigrationPreservesUnreadableDestination() throws {
    try withSandboxFixture { home, _, dest in
        let original = Data("unrecognized database format".utf8)
        try original.write(to: dest)
        AppDatabase.migrateFromSandboxIfNeeded(to: dest, home: home)
        #expect(try Data(contentsOf: dest) == original)
    }
}

@Test func sandboxMigrationPreservesOtherTablesAndCopiesOnlyToEmptyStore() throws {
    try withSandboxFixture { home, _, dest in
        let current = try DatabaseQueue(path: dest.path)
        try current.write { db in
            try db.execute(sql: "CREATE TABLE futureData(value TEXT); INSERT INTO futureData VALUES ('keep')")
        }
        try current.close()
        AppDatabase.migrateFromSandboxIfNeeded(to: dest, home: home)
        let preserved = try DatabaseQueue(path: dest.path)
        let row = try preserved.read { try String.fetchOne($0, sql: "SELECT value FROM futureData") }
        #expect(row == "keep")
        try preserved.write { try $0.execute(sql: "DELETE FROM futureData") }
        try preserved.close()
        AppDatabase.migrateFromSandboxIfNeeded(to: dest, home: home)
        let migrated = try DatabaseQueue(path: dest.path)
        let path = try migrated.read { try String.fetchOne($0, sql: "SELECT filePath FROM documents") }
        #expect(path == dest.deletingLastPathComponent().appendingPathComponent("documents/test.pdf").path)
        #expect(try migrated.read { try AppDatabase.quickCheckRows($0) } == ["ok"])
        try migrated.close()
    }
}

@Test func databaseCreatesAllTables() async throws {
    let db = try AppDatabase.makeEmpty()
    let tables = try await db.dbWriter.read { db in
        try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name")
    }

    #expect(tables.contains("applications"))
    #expect(tables.contains("ignoredHashes"))
    #expect(tables.contains("interviewSessions"))
    #expect(tables.contains("contacts"))
    #expect(tables.contains("offers"))
    #expect(tables.contains("userProfile"))
    #expect(tables.contains("anonymousSignals"))
    #expect(tables.contains("streakData"))
    #expect(tables.contains("interviewCountdowns"))
    #expect(tables.contains("aiProviders"))
    #expect(tables.contains("aiFeatureRouting"))
    #expect(tables.contains("interviewTemplates"))
    #expect(tables.contains("prepNotes"))
    #expect(tables.contains("documents"))
    #expect(tables.contains("applicationPackets"))
    #expect(tables.contains("applicationExecutionAttempts"))
    #expect(tables.contains("applicationFieldAudit"))
    #expect(tables.contains("jobFreshness"))
}

@Test func databaseSeedsDefaultProviders() async throws {
    let db = try AppDatabase.makeEmpty()
    let count = try await db.dbWriter.read { db in
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM aiProviders")
    }
    #expect(count == 4)
}

@Test func databaseSeedsDefaultRouting() async throws {
    let db = try AppDatabase.makeEmpty()
    let count = try await db.dbWriter.read { db in
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM aiFeatureRouting")
    }
    #expect(count == 8)
}

@Test func databaseSeedsSingletonProfile() async throws {
    let db = try AppDatabase.makeEmpty()
    let profile = try await db.dbWriter.read { db in
        try UserProfile.fetchOne(db, key: 1)
    }
    #expect(profile != nil)
    #expect(profile?.firstName == "")
    #expect(profile?.minMatchScore == 65)
}

@Test func applicationStoreCRUD() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let app = Application.new(id: "test-1", title: "Software Engineer", company: "Google", platform: "greenhouse")
    try await store.save(app)

    let fetched = try await store.fetch(id: "test-1")
    #expect(fetched != nil)
    #expect(fetched?.title == "Software Engineer")
    #expect(fetched?.company == "Google")
    #expect(fetched?.status == "discovered")

    try await store.delete(id: "test-1")
    let deleted = try await store.fetch(id: "test-1")
    #expect(deleted == nil)
}

@Test func applicationStoreStatusTransitions() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let app = Application.new(id: "test-2", title: "SWE", company: "Meta", platform: "lever")
    try await store.save(app)

    // Valid: discovered -> matched
    try await store.updateStatus(id: "test-2", status: .matched)
    let matched = try await store.fetch(id: "test-2")
    #expect(matched?.status == "matched")

    // Valid: matched -> applied
    try await store.updateStatus(id: "test-2", status: .applied)
    let applied = try await store.fetch(id: "test-2")
    #expect(applied?.status == "applied")
    #expect(applied?.appliedAt != nil)
}

@Test func applicationStoreRejectsInvalidTransition() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let app = Application.new(id: "test-3", title: "PM", company: "Apple", platform: "greenhouse")
    try await store.save(app)

    // Invalid: discovered -> offer
    do {
        try await store.updateStatus(id: "test-3", status: .offer)
        #expect(Bool(false), "Should have thrown")
    } catch {
        #expect(error is ApplicationStoreError)
    }
}

@Test func supervisedApplicationExecutionRequiresExplicitSubmissionConfirmation() async throws {
    let db = try AppDatabase.makeEmpty()
    let applicationStore = ApplicationStore(database: db)
    let executionStore = ApplicationExecutionStore(database: db)

    let application = Application.new(
        id: "execution-1",
        title: "Software Engineer",
        company: "Acme",
        platform: "greenhouse"
    )
    try await applicationStore.save(application)

    var answers = ApplicationAnswers()
    answers.firstName = "Jane"
    answers.lastName = "Smith"
    answers.email = "jane@example.com"

    let packet = try await executionStore.createPacket(applicationId: application.id, answers: answers)
    #expect(packet.version == 1)
    #expect(packet.status == ApplicationPacketStatus.ready.rawValue)

    let url = URL(string: "https://boards.greenhouse.io/acme/jobs/123")!
    do {
        _ = try await executionStore.startExecution(
            applicationId: "different-application",
            packet: packet,
            mode: .assistWebView,
            ats: .greenhouse,
            sourceURL: url
        )
        Issue.record("A packet from another application unexpectedly started")
    } catch {
        #expect(error is ApplicationExecutionStoreError)
    }

    do {
        _ = try await executionStore.startExecution(
            applicationId: application.id,
            packet: packet,
            mode: .assistWebView,
            ats: .greenhouse,
            sourceURL: URL(string: "http://boards.greenhouse.io/acme/jobs/123")!
        )
        Issue.record("An insecure application URL unexpectedly started")
    } catch {
        #expect(error is ApplicationExecutionStoreError)
    }

    let execution = try await executionStore.startExecution(
        applicationId: application.id,
        packet: packet,
        mode: .assistWebView,
        ats: .greenhouse,
        sourceURL: url
    )
    await executionStore.markFilled(
        id: execution.id,
        filledCount: 2,
        filledFields: ["first_name", "email"],
        skippedFields: ["resume"],
        observedURL: url.absoluteString
    )

    let awaitingReview = await executionStore.fetchLatestExecution(applicationId: application.id)
    #expect(awaitingReview?.status == ApplicationExecutionStatus.awaitingReview.rawValue)
    #expect(awaitingReview?.userApproved == false)
    #expect(awaitingReview?.filledFields == ["first_name", "email"])

    await executionStore.markSubmissionDetected(id: execution.id, observedURL: url.absoluteString)
    let detected = await executionStore.fetchLatestExecution(applicationId: application.id)
    #expect(detected?.status == ApplicationExecutionStatus.submissionDetected.rawValue)
    #expect(detected?.userApproved == false)
    #expect(detected?.finishedAt == nil)

    await executionStore.confirmSubmitted(id: execution.id, observedURL: url.absoluteString)
    let submitted = await executionStore.fetchLatestExecution(applicationId: application.id)
    #expect(submitted?.status == ApplicationExecutionStatus.submitted.rawValue)
    #expect(submitted?.userApproved == true)
    #expect(submitted?.finishedAt != nil)
}

@Test func supervisedApplicationPacketsAreVersionedAndFreshnessIsLocal() async throws {
    let db = try AppDatabase.makeEmpty()
    let applicationStore = ApplicationStore(database: db)
    let executionStore = ApplicationExecutionStore(database: db)
    let foundationStore = ApplicationAgentFoundationStore(database: db)

    let application = Application.new(id: "execution-2", title: "PM", company: "Acme", platform: "ashby")
    try await applicationStore.save(application)

    let firstPacket = try await executionStore.createPacket(applicationId: application.id, answers: ApplicationAnswers())
    let secondPacket = try await executionStore.createPacket(applicationId: application.id, answers: ApplicationAnswers())
    #expect(firstPacket.version == 1)
    #expect(secondPacket.version == 2)

    let audit = ApplicationFieldAudit.new(
        entityType: "applicationPacket",
        entityId: firstPacket.id,
        applicationId: application.id,
        fieldName: "email",
        operation: "read",
        actor: "system",
        source: "preflight",
        valuePolicy: "redacted"
    )
    try await foundationStore.saveAudit(audit)
    let auditRows = try await foundationStore.fetchAudit(entityType: "applicationPacket", entityId: firstPacket.id)
    #expect(auditRows.count == 1)
    #expect(auditRows.first?.valuePolicy == "redacted")

    let freshness = JobFreshness.new(applicationId: application.id, source: "local-test")
    try await foundationStore.saveFreshness(freshness)
    #expect(try await foundationStore.fetchFreshness(applicationId: application.id) == freshness)

    try await applicationStore.delete(id: application.id)
    #expect(try await foundationStore.fetchFreshness(applicationId: application.id) == nil)
    // Execution packets and field audits are intentionally soft-linked and
    // remain available for a local audit after the application is removed.
    let packetCount = try await db.dbWriter.read { db in
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM applicationPackets WHERE applicationId = ?", arguments: [application.id])
    }
    #expect(packetCount == 2)
}

@Test func applicationStoreFiltering() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    var app1 = Application.new(id: "f1", title: "SWE", company: "Google", platform: "greenhouse")
    app1.matchScore = 85
    var app2 = Application.new(id: "f2", title: "PM", company: "Meta", platform: "lever")
    app2.matchScore = 60

    try await store.save(app1)
    try await store.save(app2)

    let googleOnly = try await store.fetchAll(company: "Google")
    #expect(googleOnly.count == 1)

    let highScore = try await store.fetchAll(minScore: 80)
    #expect(highScore.count == 1)
    #expect(highScore.first?.company == "Google")

    let searchPM = try await store.fetchAll(search: "PM")
    #expect(searchPM.count == 1)
}

@Test func ignoreListHashConsistency() async throws {
    let hash1 = IgnoreList.makeHash(title: "Software Engineer", company: "Google")
    let hash2 = IgnoreList.makeHash(title: "Software Engineer", company: "Google")
    #expect(hash1 == hash2)

    let hash3 = IgnoreList.makeHash(title: "software engineer", company: "google")
    #expect(hash1 == hash3) // Case insensitive
}

@Test func ignoreListStore() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let ignored = try await store.isIgnored(title: "SWE", company: "Meta")
    #expect(!ignored)

    try await store.addToIgnoreList(title: "SWE", company: "Meta")
    let nowIgnored = try await store.isIgnored(title: "SWE", company: "Meta")
    #expect(nowIgnored)

    // Case insensitive
    let caseIgnored = try await store.isIgnored(title: "swe", company: "meta")
    #expect(caseIgnored)
}

@Test func contactStoreCRUD() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ContactStore(database: db)

    let contact = Contact.new(name: "John Doe", company: "Google", role: "Recruiter")
    try await store.save(contact)

    let fetched = try await store.fetch(id: contact.id)
    #expect(fetched?.name == "John Doe")
    #expect(fetched?.company == "Google")

    let byCompany = try await store.fetchByCompany("Google")
    #expect(byCompany.count == 1)

    try await store.delete(id: contact.id)
    let deleted = try await store.fetch(id: contact.id)
    #expect(deleted == nil)
}

@Test func offerTotalCompCalculation() async throws {
    var offer = Offer.new(applicationId: "app-1")
    offer.baseSalary = 200_000
    offer.equityValue = 400_000
    offer.equityVestingYears = 4
    offer.signingBonus = 50_000
    offer.annualBonusPct = 15.0

    // 200k + 100k equity/yr + 50k signing + 30k bonus = 380k
    #expect(offer.totalFirstYearComp == 380_000)
}

@Test func discoveryInsertDoesNotOverwriteExistingApplication() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    var existing = Application.new(id: "insert-only", title: "Original", company: "Acme", platform: "test")
    existing.status = ApplicationStatus.applied.rawValue
    existing.notes = "Keep this note"
    try await store.save(existing)

    var duplicate = existing
    duplicate.title = "Discovered replacement"
    duplicate.status = ApplicationStatus.discovered.rawValue

    do {
        try await store.insert(duplicate)
        Issue.record("Duplicate discovery insert unexpectedly succeeded")
    } catch {
        // Expected: insert-only discovery must reject an existing primary key.
    }

    let fetched = try await store.fetch(id: existing.id)
    #expect(fetched?.title == "Original")
    #expect(fetched?.status == ApplicationStatus.applied.rawValue)
    #expect(fetched?.notes == "Keep this note")
}

@Test func sessionStoreCRUD() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = SessionStore(database: db)

    let session = InterviewSession(
        id: UUID().uuidString,
        date: ISO8601DateFormatter().string(from: Date()),
        durationSeconds: 1800,
        interviewType: InterviewType.behavioral.rawValue,
        difficulty: DifficultyLevel.mid.rawValue,
        language: "English",
        overallScore: 78,
        categoryScores: "[]",
        strengths: "[]",
        weaknesses: "[]",
        suggestedAnswers: "[]",
        summary: "Good session",
        transcript: "[]",
        jobDescription: "",
        resumeContext: "",
        aiProvider: "gemini",
        aiModel: "gemini-2.0-flash"
    )

    try await store.save(session)
    let count = try await store.count()
    #expect(count == 1)

    let fetched = try await store.fetch(id: session.id)
    #expect(fetched?.overallScore == 78)
}

@Test func signalStoreCapAt500() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = SignalStore(database: db)

    // Insert 505 signals
    for i in 0..<505 {
        let signal = AnonymousSignal(
            id: UUID().uuidString,
            timestamp: ISO8601DateFormatter().string(from: Date()),
            company: "Company\(i)",
            role: "SWE",
            interviewType: "behavioral",
            difficulty: "mid",
            overallScore: 70,
            categoryScores: "[]",
            durationSeconds: 1800
        )
        try await store.save(signal)
    }

    let count = try await store.count()
    #expect(count == 500)
}
