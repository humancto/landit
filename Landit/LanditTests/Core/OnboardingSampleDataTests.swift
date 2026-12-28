import Foundation
import Testing
@testable import Landit

@Suite("Onboarding sample-data choice")
struct OnboardingSampleDataTests {
    private func isolatedDefaults() -> (UserDefaults, String) {
        let suite = "landit.tests.sample.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test @MainActor func toggleDefaultsOn() {
        #expect(OnboardingViewModel().seedSampleData)
    }

    @Test func toggleOffWritesNothing() async throws {
        let db = try AppDatabase.makeEmpty()
        let (defaults, suite) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: SampleData.bannerDismissedKey)

        let outcome = await OnboardingViewModel.applySampleDataChoice(false, database: db, defaults: defaults)
        guard case .skippedByUser = outcome else { Issue.record("unexpected \(outcome)"); return }
        #expect(try await SampleDataSeeder.sampleRowCount(db) == 0)
        #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM applications") == 0)
        #expect(defaults.bool(forKey: SampleData.bannerDismissedKey))
    }

    @Test func toggleOnSeedsAndResetsBanner() async throws {
        let db = try AppDatabase.makeEmpty()
        let (defaults, suite) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: SampleData.bannerDismissedKey)

        let outcome = await OnboardingViewModel.applySampleDataChoice(true, database: db, defaults: defaults, now: SampleFixture.now)
        guard case .seeded = outcome else { Issue.record("unexpected \(outcome)"); return }
        #expect(try await SampleFixture.flaggedCounts(db) == SampleFixture.expectedFlagged)
        #expect(defaults.object(forKey: SampleData.bannerDismissedKey) == nil)
    }

    @Test func existingDataSkipsAndKeepsBannerFlag() async throws {
        let db = try AppDatabase.makeEmpty()
        try await ApplicationStore(database: db).insert(SampleFixture.realApplication())
        let (defaults, suite) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: SampleData.bannerDismissedKey)

        let outcome = await OnboardingViewModel.applySampleDataChoice(true, database: db, defaults: defaults)
        guard case .skippedExistingData = outcome else { Issue.record("unexpected \(outcome)"); return }
        #expect(defaults.bool(forKey: SampleData.bannerDismissedKey))
        #expect(try await SampleDataSeeder.sampleRowCount(db) == 0)
    }

    @Test func seedFailureIsReportedNotThrown() async throws {
        let db = try AppDatabase.makeEmpty()
        try await SampleFixture.insert(db, """
            CREATE TRIGGER fail_app_insert BEFORE INSERT ON applications
            BEGIN SELECT RAISE(ABORT, 'injected failure'); END
            """)
        let (defaults, suite) = isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let outcome = await OnboardingViewModel.applySampleDataChoice(true, database: db, defaults: defaults)
        guard case .failed = outcome else { Issue.record("unexpected \(outcome)"); return }
        #expect(try await SampleDataSeeder.sampleRowCount(db) == 0)
    }
}
