import Foundation
import GRDB
import Testing
@testable import Landit

@Suite @MainActor struct ProductJourneyTests {
    @Test func automaticUpdatesRequireAnExplicitChoiceEvenAfterUpgrade() {
        let domain = "LanditTests.UpdateConsent.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        #expect(!UpdateManager.automaticChecksAllowed(in: defaults))
        defaults.set(true, forKey: "UpdateManager.autoChecksEnabled")
        defaults.set(true, forKey: "SUEnableAutomaticChecks")
        #expect(!UpdateManager.automaticChecksAllowed(in: defaults))
        defaults.set(true, forKey: "UpdateManager.automaticChecksOptIn.v2")
        #expect(UpdateManager.automaticChecksAllowed(in: defaults))
        defaults.set(false, forKey: "UpdateManager.automaticChecksOptIn.v2")
        #expect(!UpdateManager.automaticChecksAllowed(in: defaults))
    }

    @Test func manualJobThroughFollowUpOfferAndExport() async throws {
        let disk = try BackupTestEnv()
        defer { disk.cleanup() }
        let db = try AppDatabase(disk.pool)
        let store = ApplicationStore(database: db)
        let early = Date().addingTimeInterval(-10 * 86400)
        let id = try await store.addManual(ManualOpportunity(role: "  Design Lead ", company: " Harbor ",
            location: "Remote", link: "https://jobs.lever.co/harbor/123", notes: "Portfolio", stage: .applied), now: early)
        let applied = try #require(try await store.fetch(id: id))
        #expect(applied.title == "Design Lead" && applied.company == "Harbor")
        #expect(applied.appliedAt != nil && applied.followUpDate != nil)
        let followUps = FollowUpManager(store: store)
        #expect(try await followUps.getOverdue().map(\.id) == [id])
        let today = try await db.dbWriter.read { try TodaySnapshot.read($0, now: Date()) }
        #expect(today.next.section == .followUps && today.count(.applied) == 1)
        try await store.updateTracking(original: applied, notes: "Sent portfolio", followUp: nil)
        #expect(try await followUps.getOverdue().isEmpty)
        await #expect(throws: TrackingError.self) {
            try await store.updateTracking(original: applied, notes: "Stale draft", followUp: nil)
        }
        let edited = try #require(try await store.fetch(id: id))
        let board = PipelineViewModel()
        board.setup(store: store)
        board.startObserving()
        defer { board.stopObserving() }
        for _ in 0..<150 where board.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(board.columns[.applied]?.first?.id == id)
        await board.move(edited, to: .offer)
        #expect(try await store.fetch(id: id)?.status == "applied")
        await board.move(edited, to: .interviewing)
        await #expect(throws: TrackingError.self) {
            try await store.updateTracking(original: edited, notes: "Old stage", followUp: nil)
        }
        let interview = try #require(try await store.fetch(id: id))
        await board.move(interview, to: .offer)
        for _ in 0..<150 where board.columns[.offer]?.first?.id != id { try await Task.sleep(for: .milliseconds(10)) }
        #expect(board.columns[.offer]?.first?.id == id)
        let exported = try await DataExporter(db: db).exportJSON()
        let restored = try AppDatabase.makeEmpty()
        #expect(try await DataExporter(db: restored).importJSON(exported) == 1)
        let copy = try #require(try await ApplicationStore(database: restored).fetch(id: id))
        #expect(copy.notes == "Sent portfolio" && copy.status == "offer")
        #expect(try db.quickCheck() == ["ok"])
    }

    @Test func duplicateOrUnsafeLinkCannotReplaceNotes() async throws {
        let db = try AppDatabase.makeEmpty()
        let store = ApplicationStore(database: db)
        for url in ["http://example.com", "javascript:alert(1)", "https://person@example.com", "file:///tmp", ""] {
            let draft = ManualOpportunity(role: url.isEmpty ? " " : "Role", company: "Company", link: url)
            #expect(throws: TrackingError.self) { try draft.application(now: Date()) }
        }
        let url = "https://jobs.lever.co/harbor/123"
        let draft = ManualOpportunity(role: "Designer", company: "Harbor", link: url, notes: "Already contacted")
        let id = try await store.addManual(draft)
        var other = draft
        other.link += "/apply?utm_source=test"
        await #expect(throws: TrackingError.self) { try await store.addManual(other) }
        let external = DiscoveredJob(id: "external", title: "Product Designer", company: "Harbor",
                                     location: "Remote", url: "https://example.com/123", applyUrl: other.link,
                                     platform: "linkedin", description: "", department: "", metadata: [:])
        #expect(try await store.previouslyDiscovered([external]) == ["external"])
        #expect(try await store.count() == 1)
        #expect(try await store.fetch(id: id)?.notes == "Already contacted")
    }

    @Test func exampleDataDoesNotInflateTodayOrOfferActions() async throws {
        let db = try AppDatabase.makeEmpty()
        _ = try await SampleDataSeeder.seed(into: db)
        let store = ApplicationStore(database: db)
        let empty = try await db.dbWriter.read { try TodaySnapshot.read($0, now: Date()) }
        #expect(empty.sampleJobs > 0 && empty.count(.offer) == 0 && empty.due == 0)
        let id = try await store.addManual(ManualOpportunity(role: "Designer", company: "Jupiter", notes: "Prototype", stage: .offer))
        let today = try await db.dbWriter.read { try TodaySnapshot.read($0, now: Date()) }
        #expect(today.count(.offer) == 1 && today.next.status == .offer)
        let list = JobsListViewModel()
        list.setup(store: store)
        list.statusFilter = .offer
        list.startObserving()
        defer { list.stopObserving() }
        for _ in 0..<150 where list.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(list.applications.map(\.id) == [id] && list.exampleCount == 0)
        list.clearFilters()
        list.searchText = "prototype"
        list.isLoading = true
        list.restartObservation()
        for _ in 0..<150 where list.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(list.selectedApp?.id == id && list.totalCount == 1)
    }

    @Test func requestedJobBeyondFirstPageRemainsEditable() async throws {
        let db = try AppDatabase.makeEmpty()
        let store = ApplicationStore(database: db)
        let older = try await store.addManual(ManualOpportunity(role: "Lead", company: "One"), now: .distantPast)
        _ = try await store.addManual(ManualOpportunity(role: "Staff", company: "Two"))
        let list = JobsListViewModel()
        list.setup(store: store)
        list.displayLimit = 1
        list.requestedID = older
        list.startObserving()
        defer { list.stopObserving() }
        for _ in 0..<150 where list.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        let job = try #require(list.selectedApp)
        #expect(job.id == older && list.applications.first?.id == older)
        try await store.updateTracking(original: job, notes: "Call Tuesday", followUp: nil)
        for _ in 0..<150 where list.selectedApp?.notes != "Call Tuesday" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(list.selectedApp?.notes == "Call Tuesday" && list.selectedApp?.id == older)
    }

    @Test func searchDraftSurvivesRelaunchOnlyWhenSavedAndNeverGrantsAccess() throws {
        let suite = "Landit.Product." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let search = SourcesConfigViewModel(defaults: prefs)
        search.searchQueries = "Designer\nDESIGNER"
        search.roleDraft = " Product Designer "
        search.locationDraft = "Remote"
        search.selection.himalayas.country = "IN"
        search.selection.himalayas.seniority = "Senior"
        search.selection.himalayas.scheduled = true
        #expect(search.buildConfig().queries == ["Designer", "Product Designer"])
        #expect(search.buildConfig().locations == ["Remote"])
        #expect(search.selectedCompanies.isEmpty)
        let item = search.savedSearch(name: "  Remote design ")
        try search.library.add(item)
        #expect(throws: SavedSearchLibrary.LibraryError.self) { try search.library.add(search.savedSearch(name: "remote design")) }
        search.selection.himalayas.scheduled = false
        search.selection.himalayas.enabled = false
        search.selection.himalayas.country = "US"
        let reopened = SourcesConfigViewModel(defaults: prefs)
        #expect(reopened.roles.isEmpty)
        reopened.restoreSearch(try #require(reopened.library.items.first))
        #expect(reopened.roles == item.roles && reopened.places == item.locations)
        #expect(reopened.selection.himalayas.country == "IN")
        #expect(!reopened.selection.himalayas.enabled && !reopened.selection.himalayas.scheduled)
        #expect(!reopened.selection.jobSpy && !AutomationConsent.discoveryAllowed(in: prefs))
        #expect(AutomationConsent.scoringProvider(in: prefs) == nil)
        try reopened.library.remove(id: item.id)
        #expect(SavedSearchLibrary(defaults: prefs).items.isEmpty)
    }

    @Test func automationStartsOffAndRequiresIndependentProviderConsent() async throws {
        let suite = "Landit.Automation." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(true, forKey: "scheduleEnabled")
        #expect(!AutomationConsent.discoveryAllowed(in: prefs))
        prefs.set(true, forKey: AutomationConsent.discoveryKey)
        #expect(AutomationConsent.discoveryAllowed(in: prefs))
        #expect(AutomationConsent.scoringProvider(in: prefs) == nil)
        prefs.set("invalid", forKey: AutomationConsent.scoringKey)
        #expect(AutomationConsent.scoringProvider(in: prefs) == nil)
        prefs.set(AIProvider.ollama.rawValue, forKey: AutomationConsent.scoringKey)
        #expect(!AutomationConsent.allowsScoring(.gemini, in: prefs))
        let db = try AppDatabase.makeEmpty()
        let store = ProfileStore(database: db)
        var profile = try #require(try await store.fetch())
        profile.firstName = "Avery"
        try await store.save(profile)
        try await store.setMinimumScore(79)
        let updated = try #require(try await store.fetch())
        #expect(updated.firstName == "Avery" && updated.minMatchScore == 79)
    }

    @Test func navigationAndInterviewHandoff() {
        let sections = SidebarGroup.allCases.flatMap(\.sections)
        #expect(Set(sections) == Set(SidebarSection.allCases))
        #expect(sections.count == SidebarSection.allCases.count)
        #expect(SidebarSection.discovery.matches("himalayas SEARCH"))
        #expect(SidebarSection.jobs.matches("notes"))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        var today = TodaySnapshot()
        today.due = 3
        today.upcoming = InterviewCountdownItem(id: "meeting", company: "Jupiter", role: "Designer",
                                               interviewDate: formatter.string(from: Date()), notificationsEnabled: false)
        #expect(today.next.countdownID == "meeting" && today.next.section == .upcoming)
    }
}

@Suite @MainActor struct DataProtectionJourneyTests {
    @Test func narrowCleanupProtectsManualActiveAndAnnotatedJobs() async throws {
        let db = try AppDatabase.makeEmpty()
        let store = ApplicationStore(database: db)
        let old = Date().addingTimeInterval(-90 * 86400)
        _ = try await store.addManual(ManualOpportunity(role: "Counsel", company: "A"), now: old)
        for (i, stage) in ["applied", "offer", "interviewing", "matched", "discovered", "skipped"].enumerated() {
            var row = Application.new(id: "custom-\(i)", title: "Lead \(i)", company: "North", platform: "lever")
            row.status = stage
            row.discoveredAt = CachedFormatters.iso8601.string(from: old)
            row.matchScore = 10
            if stage == "discovered" { row.notes = "Follow up on referral" }
            try await store.save(row)
        }
        #expect(try await store.countBelowScore(40) == 1)
        #expect(try await store.countOlderThan(days: 7) == 1)
        #expect(try await store.countForCleanup(.discovered) == 0)
        #expect(try await store.deleteByStatus(.discovered) == 0)
        #expect(try await store.deleteOlderThan(days: 7) == 1)
        #expect(try await store.deleteBelowScore(40) == 0)
        #expect(try await store.count() == 6)
    }

    @Test func offerEntryComparisonAndDeletionRemainLocal() async throws {
        #expect(Offer.wholeDollars("$105,000") == 105000)
        for value in ["-12", "12.34", "123K", "NaN", "12,34"] { #expect(Offer.wholeDollars(value) == nil) }
        var offer = Offer.new(company: "North")
        offer.baseSalary = 100000
        offer.annualBonusPct = .infinity
        #expect(!offer.validCompensation)
        offer.annualBonusPct = 12.5
        offer.equityValue = 40000
        offer.signingBonus = 5000
        #expect(offer.validCompensation && offer.totalFirstYearComp == 127500)
        let db = try AppDatabase.makeEmpty()
        let store = OfferStore(database: db)
        let vm = OffersViewModel()
        vm.setup(store: store)
        #expect(await vm.saveOffer(offer))
        #expect(vm.realOfferCount == 1 && vm.offers.first?.company == "North")
        #expect(try await store.fetch(id: offer.id)?.totalFirstYearComp == 127500)
        await vm.deleteOffer(offer.id)
        #expect(vm.offers.isEmpty)
        offer.baseSalary = Int.max
        #expect(!offer.validCompensation)
    }
}
