import Foundation
import GRDB
import Testing
@testable import Landit

@Test func exportsIncludeApplicationsBeyondOldLimit() async throws {
    let db = try AppDatabase.makeEmpty()
    try await db.dbWriter.write { connection in
        try connection.execute(sql: """
            WITH RECURSIVE ids(n) AS (
                SELECT 1 UNION ALL SELECT n + 1 FROM ids WHERE n < 10001
            )
            INSERT INTO applications(id, title, company, platform)
            SELECT 'row-' || n, 'Job', 'Example', 'fixture' FROM ids
            """)
    }
    let exporter = DataExporter(db: db)
    let export = try await exporter.prepareJSONExport()
    #expect(export.exceedsImportLimit)
    let bundle = try JSONDecoder().decode(DataExporter.ExportBundle.self, from: export.data)
    #expect(bundle.applications.count == 10001)
    let csv = String(decoding: try await exporter.exportCSV(), as: UTF8.self)
    #expect(csv.split(separator: "\n").count == 10002)
}

@Test func csvProtectsFormulaLikeFieldsAndJSONPreservesOriginalValues() async throws {
    let db = try AppDatabase.makeEmpty()
    let title = "=1+2"
    let item = Application.new(id: "fixture", title: title, company: "Jobs, \"West\"",
                               platform: " +entry", location: "＠remote")
    try await db.dbWriter.write { try item.insert($0) }
    let exporter = DataExporter(db: db)
    let csv = String(decoding: try await exporter.exportCSV(), as: UTF8.self)
    #expect(csv.contains("\"\t=1+2\",\"Jobs, \"\"West\"\"\",\"\t +entry\""))
    #expect(csv.contains("\"\t＠remote\""))
    let bundle = try JSONDecoder().decode(DataExporter.ExportBundle.self, from: await exporter.exportJSON())
    #expect(bundle.applications.first?.title == title)
}

@Test
func jsonImportRejectsMalformedJSONWithoutWrites() async throws {
    let db = try AppDatabase.makeEmpty()
    let exporter = DataExporter(db: db)

    do {
        _ = try await exporter.importJSON(Data(#"{"applications":[]}"#.utf8))
        Issue.record("Malformed export unexpectedly imported")
    } catch {
        // Expected: required bundle fields are missing.
    }

    let applications = try await ApplicationStore(database: db).fetchAll()
    let contacts = try await ContactStore(database: db).fetchAll()
    #expect(applications.isEmpty)
    #expect(contacts.isEmpty)
}

@Test
func jsonImportRejectsInvalidRecordBeforeAnyWrite() async throws {
    let db = try AppDatabase.makeEmpty()
    let exporter = DataExporter(db: db)
    let validApplication = Application.new(
        id: "valid-before-invalid",
        title: "Software Engineer",
        company: "Acme",
        platform: "test"
    )
    let invalidContact = Contact.new(name: String(repeating: "x", count: 50_001))
    let data = try exportData(
        applications: [validApplication],
        contacts: [invalidContact]
    )

    do {
        _ = try await exporter.importJSON(data)
        Issue.record("Oversized record unexpectedly imported")
    } catch let error as DataExporter.ImportError {
        guard case let .invalidRecord(collection, index, _) = error else {
            Issue.record("Unexpected import error: \(error)")
            return
        }
        #expect(collection == "contact")
        #expect(index == 0)
    } catch {
        Issue.record("Unexpected error type: \(error)")
    }

    let application = try await ApplicationStore(database: db).fetch(id: validApplication.id)
    let contacts = try await ContactStore(database: db).fetchAll()
    #expect(application == nil)
    #expect(contacts.isEmpty)
}

@Test
func jsonImportRejectsDuplicateIDsWithoutAnyWrite() async throws {
    let db = try AppDatabase.makeEmpty()
    let exporter = DataExporter(db: db)
    let first = Application.new(
        id: "duplicate-id",
        title: "Original",
        company: "Acme",
        platform: "test"
    )
    var conflicting = first
    conflicting.title = "Conflicting replacement"
    let data = try exportData(applications: [first, conflicting])

    do {
        _ = try await exporter.importJSON(data)
        Issue.record("Duplicate IDs unexpectedly imported")
    } catch let error as DataExporter.ImportError {
        #expect(error == .duplicateID(collection: "application", id: "duplicate-id"))
    } catch {
        Issue.record("Unexpected error type: \(error)")
    }

    let applications = try await ApplicationStore(database: db).fetchAll()
    #expect(applications.isEmpty)
}

@Test
func jsonImportRollsBackEarlierWritesWhenDatabaseConstraintFails() async throws {
    let db = try AppDatabase.makeEmpty()
    let exporter = DataExporter(db: db)
    let application = Application.new(
        id: "application-before-constraint-failure",
        title: "Software Engineer",
        company: "Acme",
        platform: "test"
    )
    var invalidContact = Contact.new(name: "Recruiter")
    // This fails the contacts.referredBy foreign key after the application
    // insert, which proves the transaction rolls earlier writes back.
    invalidContact.referredBy = "missing-contact"
    let data = try exportData(
        applications: [application],
        contacts: [invalidContact]
    )

    do {
        _ = try await exporter.importJSON(data)
        Issue.record("Foreign-key-invalid import unexpectedly succeeded")
    } catch {
        // Expected: the whole transaction must be rolled back.
    }

    let importedApplication = try await ApplicationStore(database: db).fetch(id: application.id)
    let contacts = try await ContactStore(database: db).fetchAll()
    #expect(importedApplication == nil)
    #expect(contacts.isEmpty)
}

@Test
func jsonImportPreservesValidBundleBehavior() async throws {
    let db = try AppDatabase.makeEmpty()
    let exporter = DataExporter(db: db)
    let application = Application.new(
        id: "valid-import",
        title: "Software Engineer",
        company: "Acme",
        platform: "test"
    )
    let contact = Contact.new(name: "Recruiter", company: "Acme")
    let offer = Offer.new(applicationId: application.id, company: "Acme")
    let data = try exportData(
        applications: [application],
        contacts: [contact],
        offers: [offer]
    )

    let imported = try await exporter.importJSON(data)

    #expect(imported == 3)
    #expect(try await ApplicationStore(database: db).fetch(id: application.id) != nil)
    #expect(try await ContactStore(database: db).fetch(id: contact.id) != nil)
    #expect(try await OfferStore(database: db).fetch(id: offer.id)?.applicationId == application.id)
}

private func exportData(
    applications: [Application] = [],
    contacts: [Contact] = [],
    offers: [Offer] = [],
    sessions: [InterviewSession] = []
) throws -> Data {
    let bundle = DataExporter.ExportBundle(
        applications: applications,
        contacts: contacts,
        offers: offers,
        sessions: sessions,
        exportDate: "2026-08-13T00:00:00Z"
    )
    return try JSONEncoder().encode(bundle)
}

// MARK: - Sample data (KIN-18)

private func decodeBundle(_ data: Data) throws -> DataExporter.ExportBundle {
    try JSONDecoder().decode(DataExporter.ExportBundle.self, from: data)
}

private func assertNoMarkerStrings(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
    for marker in SampleData.allMarkerStrings {
        #expect(!text.contains(marker), "export leaked sample string \(marker)", sourceLocation: sourceLocation)
    }
    #expect(!text.contains("sample-app-"), sourceLocation: sourceLocation)
}

@Test
func exportExcludesSampleRows() async throws {
    let db = try await SampleFixture.seeded()
    try await ApplicationStore(database: db).insert(SampleFixture.realApplication())
    let exporter = DataExporter(db: db)

    let json = try await exporter.exportJSON()
    let bundle = try decodeBundle(json)
    #expect(bundle.applications.map(\.id) == ["real-app-1"])
    #expect(bundle.contacts.isEmpty)
    #expect(bundle.offers.isEmpty)
    #expect(bundle.sessions.isEmpty)
    assertNoMarkerStrings(String(decoding: json, as: UTF8.self))

    let csv = String(decoding: try await exporter.exportCSV(), as: UTF8.self)
    let lines = csv.split(separator: "\n")
    #expect(lines.count == 2)
    assertNoMarkerStrings(csv)
}

@Test
func exportNullsLinksToExcludedApps_roundTrips() async throws {
    let db = try await SampleFixture.seeded()
    var offer = Offer.new(applicationId: "sample-app-5", company: "Realcorp Industries")
    offer.id = "real-offer"
    try await OfferStore(database: db).save(offer)
    try await SampleFixture.insert(db, """
        INSERT INTO interviewSessions (id, date, durationSeconds, interviewType, difficulty, overallScore,
            categoryScores, summary, applicationId, aiProvider, aiModel)
        VALUES ('real-session', '2026-01-01T00:00:00Z', 600, 'behavioral', 'mid', 60, '[]', 'ok', 'sample-app-5', 'x', 'y')
        """)

    let json = try await DataExporter(db: db).exportJSON()
    let bundle = try decodeBundle(json)
    #expect(bundle.offers.map(\.id) == ["real-offer"])
    #expect(bundle.offers.first?.applicationId == nil)
    #expect(bundle.sessions.map(\.id) == ["real-session"])
    #expect(bundle.sessions.first?.applicationId == nil)

    let fresh = try AppDatabase.makeEmpty()
    let imported = try await DataExporter(db: fresh).importJSON(json)
    #expect(imported == 2)
    #expect(try await OfferStore(database: fresh).fetchAll().count == 1)
    #expect(try await SessionStore(database: fresh).fetchAll().count == 1)
}

@Test
func exportNullsReferredByToExcludedContacts_roundTrips() async throws {
    let db = try await SampleFixture.seeded()
    try await SampleFixture.insert(db, """
        INSERT INTO contacts (id, name, company, referredBy) VALUES ('real-contact', 'Real Person', 'Realcorp', ?)
        """, [SampleData.contactIDs[0]])

    let json = try await DataExporter(db: db).exportJSON()
    let bundle = try decodeBundle(json)
    #expect(bundle.contacts.map(\.id) == ["real-contact"])
    #expect(bundle.contacts.first?.referredBy == nil)
    assertNoMarkerStrings(String(decoding: json, as: UTF8.self))

    let fresh = try AppDatabase.makeEmpty()
    #expect(try await DataExporter(db: fresh).importJSON(json) == 1)
    #expect(try await ContactStore(database: fresh).fetch(id: "real-contact") != nil)
}

@Test
func nullDanglingLinksKeepsLinksInsideTheBundle() throws {
    let app = Application.new(id: "a", title: "T", company: "C", platform: "p")
    var referrer = Contact.new(name: "Ref")
    referrer.id = "c-ref"
    var contact = Contact.new(name: "Friend")
    contact.referredBy = "c-ref"
    let bundle = DataExporter.ExportBundle(
        applications: [app],
        contacts: [referrer, contact],
        offers: [Offer.new(applicationId: "a")],
        sessions: [],
        exportDate: ""
    )
    let result = DataExporter.nullDanglingLinks(bundle)
    #expect(result.offers.first?.applicationId == "a")
    #expect(result.contacts.last?.referredBy == "c-ref")
}
