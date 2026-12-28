import Foundation
import os
import Testing
@testable import Landit

@MainActor @Test func letterPickerAndStaleSelectionsExcludeHimalayas() async throws {
    let db = try AppDatabase.makeEmpty()
    _ = try await SampleDataSeeder.seed(into: db)
    let jobs = ApplicationStore(database: db)
    let restricted = Application.new(id: "protected", title: "Fixture title", company: "Fixture",
                                     platform: "himalayas", description: "Restricted listing")
    try await jobs.save(restricted)
    let vm = CoverLetterViewModel(database: db)
    await vm.loadApplications()
    #expect(vm.applications.isEmpty && !vm.canGenerate)

    // A previously selected record must not be used by either generation or scoring.
    vm.applications = [restricted]
    vm.selectedAppId = restricted.id
    #expect(!vm.canGenerate && vm.selectedApp == nil)
    #expect(vm.activeJobDescription.isEmpty && vm.activeCompany.isEmpty && vm.activeRole.isEmpty)
    vm.generatedText = "Fixture draft"
    await vm.scoreCoverLetter()
    #expect(vm.error != nil && vm.scoreResult == nil)

    let manual = Application.new(id: "manual", title: "Designer", company: "Studio", platform: "manual")
    try await jobs.save(manual)
    await vm.loadApplications()
    #expect(vm.applications.map(\.id) == [manual.id])
    #expect(vm.selectedAppId.isEmpty)
    vm.selectedAppId = manual.id
    #expect(vm.canGenerate && vm.activeCompany == "Studio")
    vm.jobSource = .custom
    vm.customJobDescription = "User-supplied description"
    #expect(vm.canGenerate && vm.activeJobDescription == vm.customJobDescription)
}

@Test func himalayasFollowUpNeverResolvesAnAIProvider() async {
    let job = Application.new(id: "protected", title: "Designer", company: "Studio", platform: "himalayas")
    let service = FollowUpDraftService()
    for tone in FollowUpAttempt.Tone.allCases {
        let draft = await service.generate(application: job, tone: tone, daysSinceApplied: 8) {
            Issue.record("A protected listing reached AI provider selection.")
            return nil
        }
        #expect(draft.source == .template && draft.tone == tone)
        #expect(!draft.subject.isEmpty && !draft.body.isEmpty)
    }
}

private func remoteConfig(_ role: String = "software engineer") -> DiscoveryConfig {
    DiscoveryConfig(queries: [role], locations: ["Remote"], distanceMiles: 50, resultsPerQuery: 40,
                    remoteOnly: true, greenhouseSlugs: [], leverSlugs: [], ashbySlugs: [],
                    customCareerPages: [], roleKeywords: [role])
}

/// Explicit opt-in. Run all combinations against the same responses to
/// distinguish new coverage from ordinary churn between upstream searches.
@Test(.enabled(if: ProcessInfo.processInfo.environment["RUN_HIMALAYAS_INTEGRATION"] == "1"))
func liveHimalayasComparison() async throws {
    let suite = "Landit.HimalayasLive.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var selection = DiscoverySources(defaults: defaults)
    selection.jobSpy = ProcessInfo.processInfo.environment["RUN_JOBSPY_INTEGRATION"] == "1"
    for role in ["software engineer", "registered nurse"] {
        let config = remoteConfig(role)
        let sources: [JobSource] = selection.keyless(config: config, scheduled: false, jobSpyReady: selection.jobSpy)
            .map { source in
                if source is JobSpySource {
                    return liveJobSpySource()
                }
                return source
            }
        let disk = try BackupTestEnv()
        defer { disk.cleanup() }
        let db = try AppDatabase(disk.pool)
        let profile = try #require(try await ProfileStore(database: db).fetch())
        let store = ApplicationStore(database: db)
        let pipeline = DiscoveryPipeline(sources: sources, scorer: nil, store: store, profile: profile)
        let run = await pipeline.run(config: config)
        for result in run.sourceResults {
            print("[Himalayas] \(role) \(result.sourceName) \(result.status.displayName) \(result.jobCount)")
        }
        let him = try #require(run.sourceResults.first { $0.sourceName == "Himalayas" })
        let first = try #require(him.jobs.first)
        #expect(him.jobs.count <= 40)
        #expect(him.jobs.allSatisfy { $0.metadata["remote"] == "true" && $0.applyUrl?.hasPrefix("https://himalayas.app/") == true })
        let guid = try #require(first.url)
        let link = try await HimalayasClient.shared.verifiedApplyURL(guid: guid)
        #expect(link.absoluteString == first.applyUrl)
        #expect(run.saved > 0 && run.saveErrors == 0)
        let rows = try await store.fetchAll(limit: run.saved + 1)
        #expect(rows.count == run.saved)
        #expect(rows.contains { $0.isHimalayas && !$0.isClosedHimalayas() })
        #expect(try db.quickCheck() == ["ok"])
        let groups: [(String, [SourceRunResult])] = [
            ("Himalayas", [him]),
            ("JobSpy", run.sourceResults.filter { $0.sourceName.hasPrefix("JobSpy") }),
            ("pair", run.sourceResults.filter { $0.sourceName == "Himalayas" || $0.sourceName.hasPrefix("JobSpy") }),
            ("baseline", run.sourceResults.filter { $0.sourceName != "Himalayas" && !$0.sourceName.hasPrefix("JobSpy") }),
            ("withoutJobSpy", run.sourceResults.filter { !$0.sourceName.hasPrefix("JobSpy") }),
            ("withoutHimalayas", run.sourceResults.filter { $0.sourceName != "Himalayas" }),
            ("all", run.sourceResults),
        ]
        for (name, group) in groups where !group.isEmpty {
            let frozen = group.map { MockJobSource(name: $0.sourceName, jobs: $0.jobs) }
            let scratch = ApplicationStore(database: try AppDatabase.makeEmpty())
            let p = DiscoveryPipeline(sources: frozen, scorer: nil, store: scratch, profile: profile)
            let sample = await p.run(config: config)
            let repeated = await p.run(config: config)
            let saved = try await scratch.fetchAll(limit: sample.saved + 1)
            let exact = saved.filter { $0.title.localizedCaseInsensitiveContains(role) }.count
            #expect(sample.saved == saved.count && sample.saveErrors == 0)
            #expect(repeated.saved == 0 && repeated.saveErrors == 0)
            if name == "all" { #expect(sample.saved == run.saved) }
            print("[compare] \(role) \(name) raw=\(sample.total) kept=\(sample.saved) titlePhrase=\(exact) replay=\(repeated.saved)")
        }
    }
}

private let demoBoard = "https://himalayas.app/companies/example/jobs/"
private func posting(_ slug: String) -> String {
    let guid = demoBoard + slug
    return """
        {"guid":"\(guid)","applicationLink":"\(guid)?utm_source=api&ref=x%2By","title":"Engineer \(slug)",
         "companyName":"Fixture \(slug)","description":"<p>Private test listing</p>","expiryDate":2100000000,
         "locationRestrictions":["United States"],"timezoneRestrictions":[-8,-7],"seniority":["Senior"],
         "employmentType":"Full Time","minSalary":75,"currency":"CAD","salaryPeriod":"hourly"}
        """
}

private final class HimalayasFixture: URLProtocol, @unchecked Sendable {
    static let queries = OSAllocatedUnfairLock(initialState: [String]())
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let items = parts.queryItems ?? []
        func value(_ key: String) -> String? { items.first { $0.name == key }?.value }
        let role = value("q") ?? ""
        let page = value("page") ?? ""
        var status = 200
        let first = posting("one")
        var body = page == "1" ? "{\"jobs\":[\(first)]}" : "{\"jobs\":[]}"
        if url.path == "/jobs/api/search" {
            Self.queries.withLock { $0.append(role + page) }
            let allowed: Set<String> = ["q", "sort", "page", "country", "seniority", "worldwide"]
            if !Set(items.map(\.name)).isSubset(of: allowed) || role.isEmpty || page.isEmpty { status = 400 }
            switch role {
            case "C++ & QA":
                if !url.absoluteString.contains("C%2B%2B") || value("sort") != "salaryDesc" ||
                    value("seniority") != "Senior" || value("country") != "US" || value("worldwide") != nil {
                    status = 400
                }
                if page == "2" { body = "{\"jobs\":[\(first),\(posting("two"))]}" }
            case "Anywhere":
                if value("worldwide") != "true" || value("country") != nil { status = 400 }
                body = "{\"jobs\":[\(first),\(posting("world").replacingOccurrences(of: "\"United States\"", with: ""))]}"
            case "Partial" where page == "2": status = 429
            case "Error": status = 503
            case "Broken": body = "{}"
            case "Empty": body = "{\"jobs\":[]}"
            case "Rows": body = "{\"jobs\":[null,{},\(first),\(first)]}"
            case "Store": body = "{\"jobs\":[\(first),\(posting("two")),\(posting("three"))]}"
            default: break
            }
        } else if url.path.hasPrefix("/jobs/api/companies/example/jobs/"), items.isEmpty {
            let slug = url.lastPathComponent
            body = "{\"job\":\(posting(slug == "wrong" ? "other" : slug))}"
            if slug == "gone" { status = 410 }
            if slug == "missing" { status = 404 }
            if slug == "busy" { status = 503 }
        } else { status = 400 }
        if url.host != "himalayas.app" || url.scheme != "https" || request.httpMethod != "GET" ||
            request.httpBody != nil || ["Authorization", "Cookie", "X-API-Key"].contains(where: {
                request.value(forHTTPHeaderField: $0) != nil
            }) { status = 401 }
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "120"])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private struct HimalayasEnvironment {
    let suite = "Landit.HimalayasFixture." + UUID().uuidString
    let defaults: UserDefaults
    let clock = OSAllocatedUnfairLock(initialState: Date())
    let source: HimalayasSource

    init() {
        defaults = UserDefaults(suiteName: suite)!
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HimalayasFixture.self]
        let client = HimalayasClient(session: CredentialSession.make(configuration: config),
                                     clock: { [clock] in clock.withLock { $0 } })
        source = HimalayasSource(settings: HimalayasSettings(defaults: defaults), client: client)
    }
}

@Suite struct HimalayasTests {
    @Test func remoteDefaultsAndConsent() throws {
        let env = HimalayasEnvironment()
        defer { env.defaults.removePersistentDomain(forName: env.suite) }
        var selection = DiscoverySources(defaults: env.defaults)
        var config = remoteConfig()
        #expect(selection.keyless(config: config, scheduled: false, jobSpyReady: true).map(\.name)
                == ["Himalayas", "RemoteOK", "HN Who is Hiring"])
        #expect(!selection.keyless(config: config, scheduled: true, jobSpyReady: false).contains { $0 is HimalayasSource })
        config.locations = ["Austin"]
        config.remoteOnly = false
        #expect(!selection.himalayas.active(for: config, scheduled: false))
        config.locations.append(" remote ")
        #expect(selection.usesNativeSources(config: config, scheduled: false, jobSpyReady: false))
        selection.himalayas.country = "IN"
        selection.himalayas.order = .recent
        selection.himalayas.seniority = "Manager"
        selection.himalayas.pages = 3
        selection.himalayas.scheduled = true
        selection.jobSpy = true
        selection.save(to: env.defaults)
        let restored = DiscoverySources(defaults: env.defaults)
        #expect(restored == selection)
        #expect(restored.keyless(config: config, scheduled: true, jobSpyReady: true).map(\.name)
                == ["Himalayas", "JobSpy", "RemoteOK", "HN Who is Hiring"])
        selection.himalayas.enabled = false
        #expect(!selection.himalayas.active(for: config, scheduled: true))
    }

    @Test func geographyPayAndUnsafeRows() throws {
        func job(_ raw: String, _ country: String = "US") throws -> DiscoveredJob? {
            try JSONDecoder().decode(HimalayasListing.self, from: Data(raw.utf8)).job(country: country)
        }
        let raw = posting("pay")
        let row = try #require(try job(raw))
        #expect(row.salaryMin == nil && row.metadata["pay"] == "CAD 75+ · hourly")
        #expect(row.metadata["zones"]?.contains("UTC") == true && row.metadata["level"] == "Senior")
        #expect(row.description.contains("Private test listing") && !row.description.contains("<p>"))
        let annual = raw.replacingOccurrences(of: "CAD", with: "USD").replacingOccurrences(of: "hourly", with: "annual")
            .replacingOccurrences(of: "75,", with: "75000,")
        #expect(try job(annual)?.salaryMin == 75000)
        #expect(try job(raw, "DE") == nil)
        #expect(try job(raw, "") == nil)
        #expect(try job(raw.replacingOccurrences(of: "2100000000", with: "1")) == nil)
        for bad in ["http://himalayas.app", "https://himalayas.app.example.org", "file:///tmp", "https://himalayas.app@evil.test"] {
            #expect(try job(raw.replacingOccurrences(of: "https://himalayas.app", with: bad)) == nil)
        }
        #expect(try job(raw.replacingOccurrences(of: "pay?", with: "different?")) == nil)
    }

    @Test func requestsAreBoundedCoalescedAndKeyless() async throws {
        let env = HimalayasEnvironment()
        var settings = env.source.settings
        settings.order = .salaryDesc
        settings.seniority = "Senior"
        let source = HimalayasSource(settings: settings, client: env.source.client)
        var query = remoteConfig("C++ & QA")
        query.queries += [" c++ & qa ", ""]
        let config = query
        async let first = source.discover(config: config)
        async let duplicate = source.discover(config: config)
        let (a, b) = try await (first, duplicate)
        #expect(a.map(\.id) == b.map(\.id) && a.count == 2)
        #expect(HimalayasFixture.queries.withLock { $0.filter { $0.hasPrefix("C++") } } == ["C++ & QA1", "C++ & QA2"])
        settings.country = ""
        let worldwide = HimalayasSource(settings: settings, client: source.client)
        let global = try await worldwide.discover(config: remoteConfig("Anywhere"))
        #expect(global.map(\.location) == ["Remote · Worldwide"])
        settings.country = "US"
        let disabled = HimalayasSource(settings: settings, scheduled: true, client: source.client)
        #expect(try await disabled.discover(config: remoteConfig("Scheduled")).isEmpty)
        settings.scheduled = true
        let enabled = HimalayasSource(settings: settings, scheduled: true, client: source.client)
        #expect(try await enabled.discover(config: remoteConfig("Scheduled")).count == 1)
        #expect(HimalayasFixture.queries.withLock { $0.filter { $0.hasPrefix("Scheduled") } } == ["Scheduled1"])
    }

    @Test func fairPagingAndEmptyPageStop() async throws {
        let source = HimalayasEnvironment().source
        var config = remoteConfig()
        config.queries = (1...6).map { "Fair\($0)" }
        let result = try await source.discoverWithDiagnostics(config: config)
        #expect(result.warning != nil)
        let pages = HimalayasFixture.queries.withLock { $0.filter { $0.hasPrefix("Fair") } }
        #expect(pages == ["Fair11", "Fair21", "Fair31", "Fair41", "Fair51", "Fair12", "Fair22", "Fair32", "Fair42", "Fair52"])
        #expect(try await source.discover(config: remoteConfig("Empty")).isEmpty)
        #expect(HimalayasFixture.queries.withLock { $0.filter { $0.hasPrefix("Empty") } } == ["Empty1"])
    }

    @Test func partialResultsAndSharedCooldown() async throws {
        let env = HimalayasEnvironment()
        let result = try await env.source.discoverWithDiagnostics(config: remoteConfig("Partial"))
        #expect(result.jobs.count == 1 && result.warning == HimalayasError.limited.localizedDescription)
        env.clock.withLock { $0.addTimeInterval(119) }
        await #expect(throws: HimalayasError.limited) { try await env.source.discover(config: remoteConfig("Cooldown")) }
        #expect(!HimalayasFixture.queries.withLock { $0.contains("Cooldown1") })
        env.clock.withLock { $0.addTimeInterval(2) }
        #expect(try await env.source.discover(config: remoteConfig("Cooldown")).count == 1)
    }

    @Test func malformedRowsFailuresAndNoRetry() async throws {
        let source = HimalayasEnvironment().source
        let results = try await source.discoverWithDiagnostics(config: remoteConfig("Rows"))
        #expect(results.jobs.count == 1 && results.warning != nil)
        await #expect(throws: HimalayasError.malformed) { try await source.discover(config: remoteConfig("Broken")) }
        let db = try AppDatabase.makeEmpty()
        let profile = try #require(try await ProfileStore(database: db).fetch())
        let pipeline = DiscoveryPipeline(sources: [source], scorer: nil, store: ApplicationStore(database: db), profile: profile)
        let failed = await pipeline.run(config: remoteConfig("Error"))
        #expect(failed.failedSources.count == 1)
        #expect(failed.failedSources.first?.errorMessage == HimalayasError.unavailable.localizedDescription)
        #expect(HimalayasFixture.queries.withLock { $0.filter { $0 == "Error1" }.count } == 1)
    }

    @Test func applyChecksIdentityAndPreservesAttribution() async throws {
        let client = HimalayasEnvironment().source.client
        let link = try await client.verifiedApplyURL(guid: demoBoard + "live")
        #expect(link.absoluteString == demoBoard + "live?utm_source=api&ref=x%2By")
        for slug in ["gone", "missing"] {
            await #expect(throws: HimalayasError.closed) { try await client.verifiedApplyURL(guid: demoBoard + slug) }
            #expect(await client.isClosed(demoBoard + slug))
        }
        await #expect(throws: HimalayasError.malformed) { try await client.verifiedApplyURL(guid: demoBoard + "wrong") }
        await #expect(throws: HimalayasError.unavailable) { try await client.verifiedApplyURL(guid: demoBoard + "busy") }
        #expect(!(await client.isClosed(demoBoard + "busy")))
    }

    @Test func privateStorageExpiryAndTrackingHistory() async throws {
        let db = try AppDatabase.makeEmpty()
        let store = ApplicationStore(database: db)
        let profile = try #require(try await ProfileStore(database: db).fetch())
        let ai = ScriptedAIClient()
        let scorer = JobScorer(aiClient: ai)
        let pipeline = DiscoveryPipeline(sources: [HimalayasEnvironment().source], scorer: scorer, store: store, profile: profile)
        let run = await pipeline.run(config: remoteConfig("Store"))
        try #require(run.saved == 3 && run.saveErrors == 0 && run.scored == 0)
        let rows = try await store.fetchAll()
        try #require(rows.count == 3)
        #expect(rows.allSatisfy { $0.isHimalayas && !$0.isClosedHimalayas() && $0.himalayasDetails["pay"] != nil })
        #expect(try await store.fetchAll(forScoring: true).isEmpty)
        #expect(try await store.countUnscored() == 0)
        let sample = try #require(run.sourceResults.first?.jobs.first)
        await #expect(throws: HimalayasError.restricted) { try await scorer.score(job: sample, profile: profile) }
        await #expect(throws: HimalayasError.restricted) {
            try await ResumeTailor(aiClient: ai).tailor(job: rows[0], profile: profile)
        }
        await #expect(throws: HimalayasError.restricted) {
            try await CoverLetterGenerator(aiClient: ai).generate(job: rows[0], profile: profile)
        }
        #expect(ai.callCount == 0)
        let exporter = DataExporter(db: db)
        for data in [try await exporter.exportCSV(), try await exporter.exportJSON()] {
            #expect(!String(decoding: data, as: UTF8.self).contains("Fixture "))
        }
        var tracked = rows[0]
        tracked.notes = "Remember to follow up"
        try await store.save(tracked)
        try await store.updateStatus(id: tracked.id, status: .applied)
        try await db.dbWriter.write { connection in
            try connection.execute(sql: "INSERT INTO prepNotes (id, applicationId, noteType, content) VALUES (?, ?, ?, ?)",
                                   arguments: ["note", rows[1].id, "prep", "Existing note"])
        }
        let repeated = await pipeline.run(config: remoteConfig("Store"))
        #expect(repeated.saved == 0 && repeated.saveErrors == 0)
        try await store.retireHimalayas(closedID: rows[2].id)
        #expect(try await store.fetch(id: rows[2].id) == nil)
        try await store.retireHimalayas(now: .distantFuture)
        let history = try #require(try await store.fetch(id: tracked.id))
        #expect(history.status == "applied" && history.notes == tracked.notes && history.followUpDate != nil)
        #expect(history.description.isEmpty && history.url == nil && history.applyUrl == nil && history.isClosedHimalayas())
        let linked = try #require(try await store.fetch(id: rows[1].id))
        #expect(linked.isClosedHimalayas())
        #expect(try db.quickCheck() == ["ok"])
    }
}

@MainActor @Test func himalayasFilterFindsOlderJobsBeyondDisplayLimit() async throws {
    let store = ApplicationStore(database: try AppDatabase.makeEmpty())
    var older = Application.new(id: "remote", title: "Engineer", company: "Example", platform: "himalayas")
    older.discoveredAt = "2020-01-01"
    let recent = (0..<501).map {
        Application.new(id: "new-\($0)", title: "Engineer", company: "Local", platform: "jobspy_indeed")
    }
    try await store.insertAll([older] + recent)
    let model = JobsListViewModel()
    model.setup(store: store)
    defer { model.stopObserving() }
    model.startObserving()
    for _ in 0..<200 where model.isLoading { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.availablePlatforms == ["himalayas", "jobspy_indeed"])
    #expect(model.applications.count == 500 && model.totalCount == 502)
    model.platformFilter = "himalayas"
    model.restartObservation()
    for _ in 0..<200 where model.totalCount != 1 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.applications.map(\.id) == ["remote"])
    #expect(model.totalCount == 1 && model.loadError == nil)
}
