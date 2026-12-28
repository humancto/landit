import Foundation
import Testing
@testable import Landit

// MARK: - Follow-Up Manager Tests

@Test func followUpSchedulesAndRetrieves() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let app = Application.new(id: "fu-1", title: "SWE", company: "Google", platform: "test")
    try await store.save(app)
    try await store.updateStatus(id: "fu-1", status: .matched)
    try await store.updateStatus(id: "fu-1", status: .applied)

    let manager = FollowUpManager(store: store)
    try await manager.scheduleFollowUp(applicationId: "fu-1", days: -1) // Past date = overdue

    let overdue = try await manager.getOverdue()
    #expect(overdue.count == 1)
    #expect(overdue.first?.id == "fu-1")
}

@Test func followUpIncrements() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let app = Application.new(id: "fu-2", title: "PM", company: "Meta", platform: "test")
    try await store.save(app)
    try await store.updateStatus(id: "fu-2", status: .matched)
    try await store.updateStatus(id: "fu-2", status: .applied)

    let manager = FollowUpManager(store: store)
    try await manager.scheduleFollowUp(applicationId: "fu-2", days: -1)
    try await manager.incrementFollowUp(applicationId: "fu-2")

    let updated = try await store.fetch(id: "fu-2")
    #expect(updated?.followUpCount == 1)
}

@Test func followUpDismissClearsDate() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let app = Application.new(id: "fu-3", title: "SWE", company: "Apple", platform: "test")
    try await store.save(app)
    try await store.updateStatus(id: "fu-3", status: .matched)
    try await store.updateStatus(id: "fu-3", status: .applied)

    let manager = FollowUpManager(store: store)
    try await manager.scheduleFollowUp(applicationId: "fu-3", days: -1)
    try await manager.dismiss(applicationId: "fu-3")

    let overdue = try await manager.getOverdue()
    #expect(overdue.isEmpty)
}

// MARK: - Ghost Detector Tests

@Test func ghostDetectorFindsStaleApps() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    // Create an app applied 30 days ago
    var app = Application.new(id: "ghost-1", title: "SWE", company: "OldCo", platform: "test")
    app.status = ApplicationStatus.applied.rawValue
    let pastDate = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
    app.appliedAt = ISO8601DateFormatter().string(from: pastDate)
    try await store.save(app)

    let detector = GhostDetector(store: store)
    let ghosts = try await detector.detectGhosts(thresholdDays: 14)
    #expect(ghosts.count == 1)
    #expect(ghosts.first?.id == "ghost-1")
}

@Test func ghostDetectorIgnoresRecentApps() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    var app = Application.new(id: "recent-1", title: "SWE", company: "NewCo", platform: "test")
    app.status = ApplicationStatus.applied.rawValue
    app.appliedAt = ISO8601DateFormatter().string(from: Date())
    try await store.save(app)

    let detector = GhostDetector(store: store)
    let ghosts = try await detector.detectGhosts(thresholdDays: 14)
    #expect(ghosts.isEmpty)
}

// MARK: - Offer Calculations

@Test func offerTotalCompWithBonus() {
    var offer = Offer.new(applicationId: "test")
    offer.baseSalary = 150_000
    offer.equityValue = 200_000
    offer.equityVestingYears = 4
    offer.signingBonus = 30_000
    offer.annualBonusPct = 15.0
    // 150k + 50k equity/yr + 30k signing + 22.5k bonus = 252.5k
    #expect(offer.totalFirstYearComp == 252_500)
}

@Test func standaloneOfferPersistsWithCompany() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = OfferStore(database: db)

    var offer = Offer.new(company: "Acme")
    offer.baseSalary = 180_000
    try await store.save(offer)

    let fetched = try await store.fetch(id: offer.id)
    #expect(fetched?.applicationId == nil)
    #expect(fetched?.company == "Acme")
    #expect(fetched?.baseSalary == 180_000)
}

@Test func blankOfferApplicationIdIsNormalizedToNil() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = OfferStore(database: db)
    let offer = Offer.new(applicationId: "   ")

    try await store.save(offer)
    #expect(try await store.fetch(id: offer.id)?.applicationId == nil)
}

@Test func zeroVestingYearsDoesNotCrashCompensation() {
    var offer = Offer.new()
    offer.equityValue = 400_000
    offer.equityVestingYears = 0

    #expect(offer.totalFirstYearComp == 400_000)
}

@Test func localOfferTextParserExtractsStronglyLabelledFields() {
    let text = """
    Base salary: $180,000 per year.
    Target annual bonus: 15%.
    Equity grant: $400,000 vesting over 4 years.
    Signing bonus: $30,000.
    PTO: 20 days. This is a fully remote role.
    """

    let offer = OfferTextParser.parse(text, fileName: "acme-offer.txt")
    #expect(offer?.baseSalary == 180_000)
    #expect(offer?.equityValue == 400_000)
    #expect(offer?.equityVestingYears == 4)
    #expect(offer?.signingBonus == 30_000)
    #expect(offer?.annualBonusPct == 15)
    #expect(offer?.ptoDays == 20)
    #expect(offer?.remotePolicy == "remote")
}

@Test func localOfferTextParserRejectsUnlabelledNumbers() {
    let offer = OfferTextParser.parse("The interview is scheduled for 2026 and the code is 12345.")
    #expect(offer == nil)
}

// MARK: - Application Status Workflow

@Test func fullApplicationLifecycle() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let app = Application.new(id: "lc-1", title: "SWE", company: "Test", platform: "test")
    try await store.save(app)

    try await store.updateStatus(id: "lc-1", status: .matched)
    try await store.updateStatus(id: "lc-1", status: .applied)
    try await store.updateStatus(id: "lc-1", status: .interviewing)
    try await store.updateStatus(id: "lc-1", status: .offer)
    try await store.updateStatus(id: "lc-1", status: .archived)

    let final_ = try await store.fetch(id: "lc-1")
    #expect(final_?.status == ApplicationStatus.archived.rawValue)
}

@Test func countAppliedToday() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let app = Application.new(id: "today-1", title: "SWE", company: "Test", platform: "test")
    try await store.save(app)
    try await store.updateStatus(id: "today-1", status: .matched)
    try await store.updateStatus(id: "today-1", status: .applied)

    let count = try await store.countAppliedToday()
    #expect(count == 1)
}
