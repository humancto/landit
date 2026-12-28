import Foundation
import Testing
@testable import Landit

// Predicates that decide which empty state (and which CTA) a section shows.

// MARK: - Jobs

@MainActor @Test func jobsHasNoActiveFiltersByDefault() {
    let vm = JobsListViewModel()
    #expect(vm.hasActiveFilters == false)
}

@MainActor @Test func jobsSearchTextCountsAsActiveFilter() {
    let vm = JobsListViewModel()
    vm.searchText = "swift"
    #expect(vm.hasActiveFilters)
}

@MainActor @Test func jobsStatusFilterCountsAsActiveFilter() {
    let vm = JobsListViewModel()
    vm.statusFilter = .applied
    #expect(vm.hasActiveFilters)
}

@MainActor @Test func jobsPlatformFilterCountsAsActiveFilter() {
    let vm = JobsListViewModel()
    vm.platformFilter = "greenhouse"
    #expect(vm.hasActiveFilters)
}

@MainActor @Test func jobsMinScoreCountsAsActiveFilter() {
    let vm = JobsListViewModel()
    vm.minScore = 60
    #expect(vm.hasActiveFilters)
}

@MainActor @Test func jobsClearFiltersResetsEveryFilter() {
    let vm = JobsListViewModel()
    vm.searchText = "swift"
    vm.statusFilter = .applied
    vm.platformFilter = "lever"
    vm.minScore = 70
    vm.clearFilters()
    #expect(vm.hasActiveFilters == false)
    #expect(vm.searchText.isEmpty)
    #expect(vm.statusFilter == nil)
    #expect(vm.platformFilter == nil)
    #expect(vm.minScore == 0)
}

// MARK: - Pipeline

@MainActor @Test func pipelineBoardEmptyWhenNoColumnsLoaded() {
    let vm = PipelineViewModel()
    #expect(vm.isBoardEmpty)
}

@MainActor @Test func pipelineBoardEmptyWhenAllColumnsEmpty() {
    let vm = PipelineViewModel()
    vm.columns = [.matched: [], .applied: [], .interviewing: [], .offer: []]
    #expect(vm.isBoardEmpty)
}

@MainActor @Test func pipelineBoardNotEmptyWhenAnyColumnHasApplication() {
    let vm = PipelineViewModel()
    vm.columns = [.matched: [], .applied: [emptyStateTestApplication()], .interviewing: [], .offer: []]
    #expect(vm.isBoardEmpty == false)
}

// MARK: - Dashboard pipeline card

@MainActor @Test func dashboardPipelineNotEmptyWhileLoading() {
    let vm = ProfileOverviewViewModel()
    #expect(vm.isLoading)
    #expect(vm.isPipelineEmpty == false)
}

@MainActor @Test func dashboardPipelineEmptyAfterLoadWithNoJobs() {
    let vm = ProfileOverviewViewModel()
    vm.isLoading = false
    #expect(vm.isPipelineEmpty)
}

@MainActor @Test func dashboardPipelineNotEmptyWhenBreakdownFailed() {
    let vm = ProfileOverviewViewModel()
    vm.isLoading = false
    vm.pipelineLoadFailed = true
    #expect(vm.isPipelineEmpty == false)
}

@MainActor @Test func dashboardPipelineNotEmptyWithJobs() {
    let vm = ProfileOverviewViewModel()
    vm.isLoading = false
    vm.snapshot.counts = ["applied": 2]
    #expect(vm.isPipelineEmpty == false)
}

// MARK: - Housekeeping

@MainActor @Test func housekeepingNotEmptyBeforeCountsLoad() {
    let vm = HousekeepingViewModel()
    #expect(vm.isEmpty == false)
}

@MainActor @Test func housekeepingEmptyWhenLoadedWithNoJobsOrIgnored() {
    let vm = HousekeepingViewModel()
    vm.hasLoaded = true
    #expect(vm.isEmpty)
}

@MainActor @Test func housekeepingNotEmptyWithJobs() {
    let vm = HousekeepingViewModel()
    vm.hasLoaded = true
    vm.totalCount = 3
    #expect(vm.isEmpty == false)
}

@MainActor @Test func housekeepingNotEmptyWithOnlyIgnoredEntries() {
    let vm = HousekeepingViewModel()
    vm.hasLoaded = true
    vm.ignoredCount = 2
    #expect(vm.isEmpty == false)
}

@MainActor @Test func housekeepingReloadDoesNotFlashEmptyWhilePopulated() async {
    let vm = HousekeepingViewModel()
    await vm.loadCounts { HousekeepingCounts(discovered: 2, total: 5) }
    #expect(vm.isEmpty == false)

    var emptyMidReload: Bool?
    var totalMidReload: Int?
    await vm.loadCounts {
        // Simulates the in-flight window between awaits of a reload.
        await Task.yield()
        emptyMidReload = vm.isEmpty
        totalMidReload = vm.totalCount
        return HousekeepingCounts(discovered: 1, total: 4)
    }
    #expect(emptyMidReload == false)
    #expect(totalMidReload == 5)
    #expect(vm.totalCount == 4)
    #expect(vm.discoveredCount == 1)
}

@MainActor @Test func housekeepingFailedReloadKeepsPreviousCounts() async {
    struct Boom: Error {}
    let vm = HousekeepingViewModel()
    await vm.loadCounts { HousekeepingCounts(rejected: 3, total: 7) }
    await vm.loadCounts { throw Boom() }
    #expect(vm.totalCount == 7)
    #expect(vm.rejectedCount == 3)
    #expect(vm.hasLoaded)
    #expect(vm.isEmpty == false)
    #expect(vm.statusMessage.hasPrefix("Couldn't load counts"))
}

@MainActor @Test func housekeepingFailedFirstLoadNeverShowsEmpty() async {
    struct Boom: Error {}
    let vm = HousekeepingViewModel()
    await vm.loadCounts { throw Boom() }
    #expect(vm.hasLoaded == false)
    #expect(vm.isEmpty == false)
}

// MARK: - Notes

@MainActor @Test func notesClearFiltersResetsSearchAndType() {
    let vm = NotesViewModel()
    vm.searchText = "recruiter"
    vm.typeFilter = .research
    vm.clearFilters()
    #expect(vm.searchText.isEmpty)
    #expect(vm.typeFilter == nil)
}

// MARK: - Helpers

private func emptyStateTestApplication() -> Application {
    Application(
        id: UUID().uuidString,
        title: "iOS Engineer",
        company: "ACME Corp",
        platform: "test",
        url: nil,
        applyUrl: nil,
        location: nil,
        description: "",
        department: "",
        matchScore: nil,
        reasoning: nil,
        coverLetter: nil,
        skillOverlap: "[]",
        missingSkills: "[]",
        redFlags: "[]",
        improveMatch: "",
        status: ApplicationStatus.applied.rawValue,
        appliedAt: nil,
        discoveredAt: ISO8601DateFormatter().string(from: Date()),
        lastActivity: nil,
        followUpDate: nil,
        followUpCount: 0,
        salaryMin: nil,
        salaryMax: nil,
        datePosted: nil,
        source: "",
        notes: "",
        tags: "",
        tailoredResume: "",
        metadata: "{}",
        updatedAt: nil
    )
}
