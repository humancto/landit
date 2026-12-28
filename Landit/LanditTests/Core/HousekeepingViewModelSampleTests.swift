import Foundation
import Testing
@testable import Landit

@Suite("Housekeeping: remove sample data")
@MainActor
struct HousekeepingViewModelSampleTests {
    @Test func cardSurvivesClearEverythingAndRemovesSample() async throws {
        let db = try await SampleFixture.seeded()
        let vm = HousekeepingViewModel()
        vm.setup(db: db)
        await vm.loadCounts()
        #expect(vm.sampleCount == 11)
        #expect(vm.showsSampleDataCard)
        #expect(!vm.isEmpty)

        // Clear Everything deletes the sample jobs but leaves the sample
        // contact, offer, session and note flagged.
        vm.confirmAction(.clearAll)
        await vm.executeAction()
        await vm.loadCounts()
        #expect(vm.totalCount == 0)
        #expect(vm.sampleCount > 0)
        #expect(vm.isEmpty)               // the empty state renders...
        #expect(vm.showsSampleDataCard)   // ...with the sample card above it

        let removed = expectNotification(.landitSampleDataRemoved)
        vm.confirmAction(.removeSampleData)
        await vm.executeAction()
        #expect(vm.statusMessage.hasPrefix("Removed sample data"))
        #expect(vm.sampleCount == 0)
        #expect(!vm.showsSampleDataCard)
        #expect(vm.isEmpty)
        #expect(removed.fired)
        if let token = removed.token { NotificationCenter.default.removeObserver(token) }
        for table in SampleData.tables {
            #expect(try await SampleFixture.count(db, "SELECT COUNT(*) FROM \(table)") == 0)
        }
    }

    @Test func removeFromPopulatedDatabaseReportsItemCount() async throws {
        let db = try await SampleFixture.seeded()
        try await ApplicationStore(database: db).insert(SampleFixture.realApplication())
        let vm = HousekeepingViewModel()
        vm.setup(db: db)
        vm.confirmAction(.removeSampleData)
        await vm.executeAction()
        #expect(vm.statusMessage == "Removed sample data (11 items).")
        #expect(vm.totalCount == 1)
        #expect(vm.sampleCount == 0)
    }

    private final class Flag: @unchecked Sendable { var fired = false; var token: NSObjectProtocol? }

    private func expectNotification(_ name: Notification.Name) -> Flag {
        let flag = Flag()
        flag.token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
            flag.fired = true
        }
        return flag
    }
}

@MainActor @Test func dashboardFlagsSampleDataUntilRemoved() async throws {
    let db = try await SampleFixture.seeded()
    let vm = ProfileOverviewViewModel()
    await vm.load(db: db)
    #expect(vm.hasSampleData)
    #expect(vm.jobsCount == 6)  // counts include sample rows

    _ = try await SampleDataSeeder.remove(from: db)
    await vm.load(db: db)
    #expect(!vm.hasSampleData)
}
