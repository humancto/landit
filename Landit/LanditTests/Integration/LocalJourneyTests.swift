import Foundation
import GRDB
import Testing
@testable import Landit

/// Exercise production stores on disk, never the user's database or accounts.
@Suite struct LocalJourneyTests {
    @Test func applicationToOfferThroughCleanupBackupRestoreAndReopen() async throws {
        let env = try BackupTestEnv()
        defer { env.cleanup() }
        let db = try AppDatabase(env.pool)
        try #require(try await SampleDataSeeder.seed(into: db))
        let jobs = ApplicationStore(database: db)
        let job = Application.new(id: "journey", title: "Mac Engineer", company: "Example", platform: "manual")
        try await jobs.save(job)
        for status: ApplicationStatus in [.matched, .applied, .interviewing, .offer] {
            try await jobs.updateStatus(id: job.id, status: status)
            if status == .applied {
                #expect(try await jobs.fetch(id: job.id)?.followUpDate != nil)
            }
        }
        var offer = Offer.new(applicationId: job.id, company: job.company)
        offer.baseSalary = 120_000
        offer.equityValue = 40_000
        offer.annualBonusPct = 10
        try await OfferStore(database: db).save(offer)
        let exporter = DataExporter(db: db)
        let exported = try await exporter.exportJSON()
        let copy = try AppDatabase.makeEmpty()
        #expect(try await DataExporter(db: copy).importJSON(exported) == 2)
        let offers = try await OfferStore(database: copy).fetchForApplication(job.id)
        #expect(offers.map(\.totalFirstYearComp) == [142_000])
        #expect(try await SampleDataSeeder.remove(from: db) > 0)
        #expect(try await jobs.count(status: .offer) == 1)
        let manager = env.manager()
        let saved = try await manager.createBackup(kind: .manual)
        try await OfferStore(database: db).delete(id: offer.id)
        #expect(try await OfferStore(database: db).fetchAll().isEmpty)
        let outcome = try await manager.restore(saved, quiesce: {})
        guard case let .committed(safety, warnings) = outcome else { return }
        #expect(warnings.isEmpty)
        #expect(safety.kind == .preRestore)
        try env.pool.close()
        let reopened = try DatabaseQueue(path: env.root.appendingPathComponent("landit.sqlite").path,
                                         configuration: AppDatabase.makeConfiguration())
        defer { try? reopened.close() }
        let restored = try AppDatabase(reopened)
        #expect(try restored.quickCheck() == ["ok"])
        #expect(try await OfferStore(database: restored).fetch(id: offer.id)?.applicationId == job.id)
        #expect(try await ApplicationStore(database: restored).fetch(id: job.id)?.status == "offer")
        #expect(try await !SampleDataSeeder.hasSampleData(restored))
    }

    @Test func exportThenImportRetainsReferralsRegardlessOfNameOrder() async throws {
        let original = try AppDatabase.makeEmpty()
        let contacts = ContactStore(database: original)
        let referrer = Contact.new(name: "Zoe Referral")
        var contact = Contact.new(name: "Avery Contact")
        contact.referredBy = referrer.id
        try await contacts.save(referrer)
        try await contacts.save(contact)
        let export = try await DataExporter(db: original).exportJSON()
        let clean = try AppDatabase.makeEmpty()
        let importer = DataExporter(db: clean)
        #expect(try await importer.importJSON(export) == 2)
        let result = try await ContactStore(database: clean).fetchAll()
        #expect(result.count == 2)
        #expect(result.first(where: { $0.id == contact.id })?.referredBy == referrer.id)
    }
}
