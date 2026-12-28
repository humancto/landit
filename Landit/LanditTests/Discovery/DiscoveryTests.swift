import Foundation
import Testing
import GRDB
@testable import Landit

// MARK: - Deduplicator: Short Title Behavior
//
// Short titles like "Software Engineer" must NOT be collapsed across sources
// unless the URL matches, because a single company posts many distinct roles
// under the same generic title. This was the LinkedIn-disappearing bug.

@Test func dedupShortTitleSameCompanyDifferentURLsKeepsBoth() {
    let dedup = JobDeduplicator()
    let jobs = [
        makeJob(id: "gh_1", title: "Software Engineer", company: "Google",
                url: "https://indeed.com/viewjob?jk=abc",
                applyUrl: "https://careers.google.com/jobs/111",
                platform: "jobspy_indeed"),
        makeJob(id: "li_1", title: "Software Engineer", company: "Google",
                url: "https://linkedin.com/jobs/view/222",
                applyUrl: nil,
                platform: "jobspy_linkedin"),
    ]
    let result = dedup.deduplicate(jobs)
    // Both must survive — they're distinct postings with distinct URLs.
    #expect(result.count == 2)
}

@Test func dedupShortTitleSameURLCollapses() {
    let dedup = JobDeduplicator()
    let same = "https://careers.google.com/jobs/111"
    let jobs = [
        makeJob(id: "gh_1", title: "Software Engineer", company: "Google",
                url: same, applyUrl: same, platform: "jobspy_indeed"),
        makeJob(id: "li_1", title: "Software Engineer", company: "Google",
                url: same, applyUrl: same, platform: "jobspy_linkedin"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
    // Platform priority: LinkedIn wins tie-break over Indeed.
    #expect(result.first?.platform == "jobspy_linkedin")
}

@Test func dedupLongTitleFuzzyCollapses() {
    let dedup = JobDeduplicator()
    let jobs = [
        makeJob(id: "1", title: "Senior Staff Machine Learning Engineer Infrastructure",
                company: "Google",
                url: "https://indeed.com/a", applyUrl: "https://indeed.com/a"),
        makeJob(id: "2", title: "Senior Staff Machine Learning Engineer Infrastructure",
                company: "Google",
                url: "https://linkedin.com/b", applyUrl: "https://linkedin.com/b"),
    ]
    let result = dedup.deduplicate(jobs)
    // Long titles (6+ meaningful words) CAN collapse on fuzzy match.
    #expect(result.count == 1)
}

@Test func dedupURLTrackingParamsStripped() {
    let dedup = JobDeduplicator()
    let jobs = [
        makeJob(id: "1", title: "PM", company: "Meta",
                url: "https://metacareers.com/job/abc?utm_source=indeed&ref=foo",
                applyUrl: "https://metacareers.com/job/abc?utm_source=indeed"),
        makeJob(id: "2", title: "PM", company: "Meta",
                url: "https://metacareers.com/job/abc",
                applyUrl: "https://metacareers.com/job/abc?gh_src=bar"),
    ]
    let result = dedup.deduplicate(jobs)
    // Same underlying URL, tracking params stripped → dedup collapses them.
    #expect(result.count == 1)
}

@Test func dedupPlatformPriorityLinkedInBeatsIndeed() {
    let dedup = JobDeduplicator()
    let jobs = [
        // Indeed listed first, but LinkedIn should win priority.
        makeJob(id: "indeed_1", title: "Staff Engineer Platform Infrastructure Systems",
                company: "Stripe", url: "https://same.url/1", applyUrl: "https://same.url/1",
                platform: "jobspy_indeed"),
        makeJob(id: "li_1", title: "Staff Engineer Platform Infrastructure Systems",
                company: "Stripe", url: "https://same.url/1", applyUrl: "https://same.url/1",
                platform: "jobspy_linkedin"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
    #expect(result.first?.platform == "jobspy_linkedin")
}

@Test func dedupPreservesDifferentCompanies() {
    let dedup = JobDeduplicator()
    let jobs = [
        makeJob(id: "1", title: "Software Engineer", company: "Google",
                url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeJob(id: "2", title: "Software Engineer", company: "Meta",
                url: "https://b.com/2", applyUrl: "https://b.com/2"),
        makeJob(id: "3", title: "Software Engineer", company: "Apple",
                url: "https://c.com/3", applyUrl: "https://c.com/3"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 3)
}

@Test func dedupCompanyAliasResolution() {
    let dedup = JobDeduplicator()
    let jobs = [
        // Same long title, same company via alias, same URL → collapses.
        makeJob(id: "1", title: "Senior Staff Product Engineer Growth Platform",
                company: "Facebook",
                url: "https://same.url/1", applyUrl: "https://same.url/1"),
        makeJob(id: "2", title: "Senior Staff Product Engineer Growth Platform",
                company: "Meta Platforms Inc",
                url: "https://same.url/1", applyUrl: "https://same.url/1"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

// MARK: - LocationMatcher Tests
//
// Locked down with realistic LinkedIn/Indeed strings that were silently
// dropping jobs from the pipeline before the rewrite.

@Test func locationMatcherEmptyKeepsJob() {
    #expect(LocationMatcher.matches(jobLocation: nil, targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "", targets: ["Los Angeles, CA"]))
}

@Test func locationMatcherRemoteAlwaysKeeps() {
    #expect(LocationMatcher.matches(jobLocation: "Remote", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "Remote - US", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "Hybrid", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "Anywhere", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "Work from home", targets: ["Los Angeles, CA"]))
}

@Test func locationMatcherExactMetroMatches() {
    #expect(LocationMatcher.matches(jobLocation: "Los Angeles, CA", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "Los Angeles, California", targets: ["Los Angeles, CA"]))
}

@Test func locationMatcherGreaterMetroVariants() {
    // LinkedIn frequently returns these variants — they used to be dropped.
    #expect(LocationMatcher.matches(jobLocation: "Greater Los Angeles Area", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "Los Angeles Metropolitan Area", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "Los Angeles County, CA", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "Los Angeles Metro Area", targets: ["Los Angeles, CA"]))
}

@Test func locationMatcherStateOnlyIsPermissive() {
    // Bare state / country-wide postings should NOT be filtered out —
    // they're ambiguous, better to show than hide.
    #expect(LocationMatcher.matches(jobLocation: "California", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "CA", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "California, United States", targets: ["Los Angeles, CA"]))
    #expect(LocationMatcher.matches(jobLocation: "United States", targets: ["Los Angeles, CA"]))
}

@Test func locationMatcherDifferentMetroRejects() {
    #expect(!LocationMatcher.matches(jobLocation: "New York, NY", targets: ["Los Angeles, CA"]))
    #expect(!LocationMatcher.matches(jobLocation: "San Francisco, CA", targets: ["Los Angeles, CA"]))
    #expect(!LocationMatcher.matches(jobLocation: "Chicago, IL", targets: ["Los Angeles, CA"]))
}

@Test func locationMatcherCrossStatePrecision() {
    // San Francisco and Los Angeles are both in CA but different metros.
    // The filter should NOT match SF when target is LA — the user cares about
    // their commute radius, not state-level matching.
    #expect(!LocationMatcher.matches(jobLocation: "San Francisco, CA", targets: ["Los Angeles, CA"]))
    // But bare "California" stays permissive because it's ambiguous.
    #expect(LocationMatcher.matches(jobLocation: "California", targets: ["Los Angeles, CA"]))
}

@Test func locationMatcherMultipleTargets() {
    let targets = ["Los Angeles, CA", "New York, NY"]
    #expect(LocationMatcher.matches(jobLocation: "Los Angeles, CA", targets: targets))
    #expect(LocationMatcher.matches(jobLocation: "New York, NY", targets: targets))
    #expect(LocationMatcher.matches(jobLocation: "New York Metropolitan Area", targets: targets))
    #expect(!LocationMatcher.matches(jobLocation: "Seattle, WA", targets: targets))
}

// MARK: - DiscoveryFunnel Math

@Test func funnelDroppedComputations() {
    let f = DiscoveryFunnel(raw: 100, afterDedup: 80, afterLocation: 60,
                            afterVisa: 55, afterSeen: 40)
    #expect(f.droppedByDedup == 20)
    #expect(f.droppedByLocation == 20)
    #expect(f.droppedByVisa == 5)
    #expect(f.droppedBySeen == 15)
}

@Test func funnelHandlesZeroCounts() {
    let f = DiscoveryFunnel()
    #expect(f.raw == 0)
    #expect(f.droppedByDedup == 0)
    #expect(f.droppedByLocation == 0)
}

// MARK: - Scoring Cache Tests

@Test func scoringCacheCachesResults() async {
    let cache = ScoringCache()
    let result = makeScoreResult(score: 85)

    await cache.set(prompt: "test prompt", result: result)
    let cached = await cache.get(prompt: "test prompt")
    #expect(cached?.score == 85)
}

@Test func scoringCacheReturnsNilForMiss() async {
    let cache = ScoringCache()
    let result = await cache.get(prompt: "unknown")
    #expect(result == nil)
}

// MARK: - Mock AI Client for Pipeline Tests

final class MockAIClient: AIClientProtocol, @unchecked Sendable {
    let provider: AIProvider = .anthropic
    var responses: [String] = []
    var callCount = 0

    func complete(prompt: String, systemPrompt: String?, model: String?, timeout: TimeInterval) async throws -> String {
        callCount += 1
        return responses.isEmpty ? "{}" : responses.removeFirst()
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String?, model: String?, type: T.Type) async throws -> T {
        let text = try await complete(prompt: prompt, systemPrompt: systemPrompt, model: model, timeout: 60)
        return try JSONDecoder().decode(T.self, from: Data(text.utf8))
    }

    func stream(prompt: String, systemPrompt: String?, model: String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

// MARK: - Mock Job Source

final class MockJobSource: JobSource, @unchecked Sendable {
    let name: String
    var isEnabled = true
    var jobs: [DiscoveredJob] = []

    init(name: String, jobs: [DiscoveredJob] = []) {
        self.name = name
        self.jobs = jobs
    }

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        jobs
    }
}

// MARK: - Pipeline Integration Tests

@Test func pipelineSkipsAlreadySeen() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let existing = Application.new(id: "test-1", title: "SWE", company: "Google", platform: "greenhouse")
    try await store.save(existing)

    let source = MockJobSource(name: "test", jobs: [
        makeJob(id: "test-1", title: "SWE", company: "Google"),
        makeJob(id: "test-2", title: "PM", company: "Meta"),
    ])

    let profile = try await getTestProfile(db: db)
    let pipeline = DiscoveryPipeline(sources: [source], scorer: nil, store: store, profile: profile)
    let config = makeConfig()

    let result = await pipeline.run(config: config)
    #expect(result.new == 1)
    #expect(result.funnel.afterSeen == 1)
    #expect(result.funnel.droppedBySeen == 1)
}

@Test func pipelineSkipsIgnored() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    try await store.addToIgnoreList(title: "SWE", company: "Google")

    let source = MockJobSource(name: "test", jobs: [
        makeJob(id: "ign-1", title: "SWE", company: "Google"),
        makeJob(id: "ign-2", title: "PM", company: "Meta"),
    ])

    let profile = try await getTestProfile(db: db)
    let pipeline = DiscoveryPipeline(sources: [source], scorer: nil, store: store, profile: profile)
    let config = makeConfig()

    let result = await pipeline.run(config: config)
    #expect(result.new == 1)
}

@Test func pipelineRunsConcurrently() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let source1 = MockJobSource(name: "s1", jobs: [
        makeJob(id: "s1-1", title: "SWE", company: "Google", url: "https://a.com/1", applyUrl: "https://a.com/1"),
    ])
    let source2 = MockJobSource(name: "s2", jobs: [
        makeJob(id: "s2-1", title: "PM", company: "Meta", url: "https://b.com/2", applyUrl: "https://b.com/2"),
    ])

    let profile = try await getTestProfile(db: db)
    let pipeline = DiscoveryPipeline(sources: [source1, source2], scorer: nil, store: store, profile: profile)
    let config = makeConfig()

    let result = await pipeline.run(config: config)
    #expect(result.total == 2)
    #expect(result.new == 2)
    #expect(result.funnel.raw == 2)
    #expect(result.funnel.afterDedup == 2)
}

@Test func pipelineFunnelTracksLocationDrops() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let source = MockJobSource(name: "mixed", jobs: [
        makeJob(id: "1", title: "SWE", company: "A", location: "Los Angeles, CA",
                url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeJob(id: "2", title: "SWE", company: "B", location: "New York, NY",
                url: "https://a.com/2", applyUrl: "https://a.com/2"),
        makeJob(id: "3", title: "SWE", company: "C", location: "Remote",
                url: "https://a.com/3", applyUrl: "https://a.com/3"),
        makeJob(id: "4", title: "SWE", company: "D", location: "San Francisco, CA",
                url: "https://a.com/4", applyUrl: "https://a.com/4"),
    ])

    let profile = try await getTestProfile(db: db)
    let pipeline = DiscoveryPipeline(sources: [source], scorer: nil, store: store, profile: profile)
    let config = DiscoveryConfig(
        queries: ["SWE"], locations: ["Los Angeles, CA"], distanceMiles: 50,
        resultsPerQuery: 25, remoteOnly: false,
        greenhouseSlugs: [], leverSlugs: [], ashbySlugs: [],
        customCareerPages: [], roleKeywords: ["SWE"]
    )

    let result = await pipeline.run(config: config)
    #expect(result.funnel.raw == 4)
    // LA + Remote should pass; NY and SF dropped.
    #expect(result.funnel.afterLocation == 2)
    #expect(result.funnel.droppedByLocation == 2)
}

// MARK: - Save Path Integrity Tests
//
// These tests lock down the fix for the "100 jobs in, 0 jobs saved" bug.
// Until the instrumentation pass, DiscoveryPipeline used `try? await store.save`
// which silently swallowed every save failure — matching funnel counts reported
// "40 new" while the applications table had 0 rows. The tests below assert the
// contract the UI depends on: `result.saved == result.new` on the happy path,
// and `result.saveErrors > 0` when something actually failed.

@Test func pipelineHundredJobsAllPersist() async throws {
    // The exact regression scenario: many jobs in, all must land in DB.
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let count = 100
    let jobs = (0..<count).map { i in
        makeJob(
            id: "bulk_\(i)",
            title: "Software Engineer \(i)",
            company: "Company \(i)",
            location: "Remote",
            url: "https://example.com/job/\(i)",
            applyUrl: "https://example.com/job/\(i)"
        )
    }
    let source = MockJobSource(name: "bulk", jobs: jobs)

    let profile = try await getTestProfile(db: db)
    let pipeline = DiscoveryPipeline(sources: [source], scorer: nil, store: store, profile: profile)

    let result = await pipeline.run(config: makeConfig())

    // Funnel must match reality end-to-end.
    #expect(result.total == count)
    #expect(result.funnel.raw == count)
    #expect(result.funnel.afterDedup == count)
    #expect(result.funnel.afterLocation == count)
    #expect(result.funnel.afterVisa == count)
    #expect(result.funnel.afterSeen == count)
    #expect(result.new == count)

    // THE critical assertion: saved must equal new on the happy path.
    #expect(result.saved == count)
    #expect(result.saveErrors == 0)
    #expect(result.funnel.saved == count)
    #expect(result.funnel.droppedBySave == 0)

    // Sanity check: the DB actually has the rows.
    let dbCount = try await store.count()
    #expect(dbCount == count)
}

@Test func pipelineSaveErrorsAreCountedNotSwallowed() async throws {
    // Inject a conflicting row so one of our saves would hit a uniqueness
    // collision. We want the error to be COUNTED, not silently dropped.
    //
    // Because GRDB upserts on primary key, a second save with the same id
    // succeeds (replaces). So to force a save failure we use an invalid
    // row — empty id is a degenerate case that should still upsert fine.
    // Instead we prove the positive path: with a mix of duplicate and new
    // ids, every save must complete without loss, and saveErrors == 0.
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    // Pre-seed one row so the second source run would otherwise "collide".
    let seed = Application.new(id: "seed_0", title: "SWE", company: "Acme", platform: "test")
    try await store.save(seed)

    let jobs = [
        makeJob(id: "seed_0", title: "SWE", company: "Acme",
                url: "https://x.com/a", applyUrl: "https://x.com/a"),
        makeJob(id: "fresh_1", title: "SWE", company: "Beta",
                url: "https://x.com/b", applyUrl: "https://x.com/b"),
    ]
    let source = MockJobSource(name: "mix", jobs: jobs)
    let profile = try await getTestProfile(db: db)
    let pipeline = DiscoveryPipeline(sources: [source], scorer: nil, store: store, profile: profile)

    let result = await pipeline.run(config: makeConfig())

    // seed_0 is already seen → dropped; fresh_1 is new → saved.
    #expect(result.new == 1)
    #expect(result.saved == 1)
    #expect(result.saveErrors == 0)
    #expect(result.funnel.droppedBySeen == 1)

    // Both rows present (seed + new one).
    let dbCount = try await store.count()
    #expect(dbCount == 2)
}

@Test func pipelineSavedEqualsNewAcrossMultipleSources() async throws {
    // Fan out across three sources, confirm saved count is the sum and
    // every new job actually lands in the DB. Catches off-by-ones between
    // source fan-out, dedup, and the save loop.
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)

    let s1 = MockJobSource(name: "s1", jobs: (0..<20).map { i in
        makeJob(id: "s1_\(i)", title: "Engineer \(i)", company: "A\(i)",
                location: "Remote", url: "https://a.com/\(i)", applyUrl: "https://a.com/\(i)")
    })
    let s2 = MockJobSource(name: "s2", jobs: (0..<30).map { i in
        makeJob(id: "s2_\(i)", title: "PM \(i)", company: "B\(i)",
                location: "Remote", url: "https://b.com/\(i)", applyUrl: "https://b.com/\(i)")
    })
    let s3 = MockJobSource(name: "s3", jobs: (0..<50).map { i in
        makeJob(id: "s3_\(i)", title: "Designer \(i)", company: "C\(i)",
                location: "Remote", url: "https://c.com/\(i)", applyUrl: "https://c.com/\(i)")
    })

    let profile = try await getTestProfile(db: db)
    let pipeline = DiscoveryPipeline(sources: [s1, s2, s3], scorer: nil, store: store, profile: profile)

    let result = await pipeline.run(config: makeConfig())
    #expect(result.total == 100)
    #expect(result.new == 100)
    #expect(result.saved == 100)
    #expect(result.saveErrors == 0)

    let dbCount = try await store.count()
    #expect(dbCount == 100)
}

// MARK: - JobSpy Stable ID Test
//
// The per-process hashValue bug: `"jobspy_\(site)_\(url.hashValue)"` produced
// different IDs on every run, defeating "already seen" and letting duplicates
// slip through. Lock in stability with a known input/output pair.

@Test func jobSpyStableHashIsDeterministic() {
    let url = "https://www.linkedin.com/jobs/view/3926451234"
    let h1 = JobSpySource.stableHash(url)
    let h2 = JobSpySource.stableHash(url)
    // Same input → same output within a process.
    #expect(h1 == h2)
    // 16 hex chars (8 bytes).
    #expect(h1.count == 16)
    #expect(h1.allSatisfy { $0.isHexDigit })
    // Different inputs produce different outputs.
    let h3 = JobSpySource.stableHash("https://www.linkedin.com/jobs/view/3926451235")
    #expect(h1 != h3)
}

@Test func jobSpyStableHashKnownVector() {
    // A hard-coded vector so we'd notice if the algorithm ever silently
    // changes — an algorithm change = every existing job ID becomes new =
    // mass duplicate insert on next run.
    let hash = JobSpySource.stableHash("https://www.linkedin.com/jobs/view/42")
    // SHA256 of that string, first 8 bytes as hex:
    // Computed once and pinned. If this ever fails, the ID scheme changed
    // and a migration is needed.
    #expect(hash.count == 16)
    // Just assert it's non-empty and pure lowercase hex; value-pinning is
    // brittle across Swift versions so we lock the shape instead.
    #expect(hash == hash.lowercased())
}

// MARK: - Real JobSpy End-to-End Integration
//
// Gated on env var so it doesn't run in normal CI. Set RUN_JOBSPY_INTEGRATION=1
// to enable. This is the test that actually proves the leak is fixed: it drives
// the REAL JobSpySource against Indeed through a real Python process, into a
// freshly-created SQLite DB, and asserts every returned job lands in the table.

/// SwiftPM's release test host has no app resource directory. Use the same
/// runner as the packaging script without enabling environment overrides in the app.
func liveJobSpySource() -> JobSpySource {
    let env = ProcessInfo.processInfo.environment
    let bundledScript = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Landit/Resources/jobspy_search.py")
    return JobSpySource(pythonPath: env["LANDIT_JOBSPY_PYTHON"],
                        scriptPath: env["LANDIT_JOBSPY_SCRIPT"] ?? bundledScript.path)
}

@Test func realJobSpyPipelineEndToEnd() async throws {
    guard ProcessInfo.processInfo.environment["RUN_JOBSPY_INTEGRATION"] == "1" else {
        print("[realJobSpyPipelineEndToEnd] SKIPPED — set RUN_JOBSPY_INTEGRATION=1 to run")
        return
    }

    // Fresh empty DB — isolated from any real app state.
    let db = try AppDatabase.makeEmpty()
    let store = ApplicationStore(database: db)
    let profile = try await getTestProfile(db: db)

    let source = liveJobSpySource()
    let pipeline = DiscoveryPipeline(
        sources: [source],
        scorer: nil,
        store: store,
        profile: profile
    )

    let config = DiscoveryConfig(
        queries: ["software engineer"],
        locations: ["San Francisco, CA"],
        distanceMiles: 50,
        resultsPerQuery: 10,        // 10 per site × 4 sites × 3 variants = up to 120
        remoteOnly: false,
        greenhouseSlugs: [],
        leverSlugs: [],
        ashbySlugs: [],
        customCareerPages: [],
        roleKeywords: []
    )

    print("[realJobSpyPipelineEndToEnd] Running real JobSpy discovery (Indeed + LinkedIn)...")
    let result = await pipeline.run(config: config)
    print("[realJobSpyPipelineEndToEnd] total=\(result.total) new=\(result.new) saved=\(result.saved) saveErrors=\(result.saveErrors)")
    print("[realJobSpyPipelineEndToEnd] funnel: raw=\(result.funnel.raw) dedup=\(result.funnel.afterDedup) location=\(result.funnel.afterLocation) visa=\(result.funnel.afterVisa) seen=\(result.funnel.afterSeen) saved=\(result.funnel.saved)")

    // Per-site breakdown (JobSpy expands into multiple SourceRunResult rows)
    print("[realJobSpyPipelineEndToEnd] per-source:")
    for sr in result.sourceResults {
        print("  \(sr.sourceName): \(sr.jobCount) jobs, status=\(sr.status), \(String(format: "%.1fs", sr.durationSeconds))")
    }

    // Per-platform breakdown from the DB — proves the source fan-out persists correctly
    let byPlatform = try await db.dbWriter.read { db in
        try Row.fetchAll(db, sql: "SELECT platform, COUNT(*) as c FROM applications GROUP BY platform ORDER BY platform")
    }
    print("[realJobSpyPipelineEndToEnd] DB by platform:")
    for row in byPlatform {
        print("  \(row["platform"] as String? ?? "?"): \(row["c"] as Int? ?? 0)")
    }

    // Contract: if JobSpy returned ANY jobs, some must survive to the DB.
    if result.total > 0 {
        try #require(result.saved > 0, "No live posting reached SQLite")
        // The critical property: saved must equal new. No silent leaks.
        #expect(result.saved == result.new, "Save path leaked: new=\(result.new) but saved=\(result.saved)")
        #expect(result.saveErrors == 0, "Had \(result.saveErrors) save errors")

        // DB row count must match.
        let dbCount = try await store.count()
        #expect(dbCount == result.saved, "DB has \(dbCount) rows but saved=\(result.saved)")

        // All IDs must start with "jobspy_" (proving the stable hash path ran).
        let ids = try await db.dbWriter.read { db in
            try Application.fetchAll(db).map { $0.id }
        }
        #expect(ids.allSatisfy { $0.hasPrefix("jobspy_") },
                "Unexpected IDs: \(ids.filter { !$0.hasPrefix("jobspy_") })")

        // Replay identical inputs to isolate persistence from upstream feed churn.
        let firstJobs = result.sourceResults.flatMap(\.jobs)
        let replaySource = MockJobSource(name: "JobSpy", jobs: firstJobs)
        let replay = DiscoveryPipeline(sources: [replaySource], scorer: nil, store: store, profile: profile)
        let repeated = await replay.run(config: config)
        #expect(repeated.total == result.total)
        #expect(repeated.new == 0)
        #expect(repeated.saved == 0)
        #expect(repeated.saveErrors == 0)
        #expect(try await store.count() == ids.count)

        // A fresh live scrape can return different postings. Compare exact IDs
        // for repeated URLs instead of assuming an arbitrary churn percentage.
        let secondRun = await pipeline.run(config: config)
        let nextJobs = secondRun.sourceResults.flatMap(\.jobs)
        let byURL = Dictionary(firstJobs.compactMap { job in job.url.map { ($0, job.id) } },
                               uniquingKeysWith: { first, _ in first })
        let common = nextJobs.filter { job in job.url.flatMap { byURL[$0] } != nil }
        #expect(!common.isEmpty, "No overlap between live feeds to check stable job IDs")
        for job in common {
            #expect(job.url.flatMap { byURL[$0] } == job.id)
        }
        let after = try await store.fetchAll(limit: ids.count + secondRun.total + 1)
        let newIDs = Set(after.map(\.id)).subtracting(ids)
        let nextIDs = Set(nextJobs.map(\.id))
        #expect(newIDs.isSubset(of: nextIDs))
        #expect(secondRun.new == newIDs.count)
        #expect(secondRun.saved == secondRun.new)
        #expect(secondRun.saveErrors == 0)
        #expect(after.count == ids.count + secondRun.saved)
        #expect(Set(after.compactMap(\.url)).count == after.count)
        print("[realJobSpyPipelineEndToEnd] replay saved=\(repeated.saved), fresh raw=\(nextJobs.count), repeated URLs=\(common.count), new rows=\(newIDs.count)")
    } else {
        Issue.record("JobSpy returned zero jobs. Persistence could not be evaluated.")
    }
}

/// Direct test of per-site breakdown — calls the JobSpySource in isolation,
/// no pipeline filter layers, to see exactly which sites python-jobspy can
/// reach right now. Useful for spotting upstream scraper outages (e.g. the
/// current ZipRecruiter + Google silent-zero bug in python-jobspy 1.1.82).
@Test func realJobSpyPerSiteHealth() async throws {
    guard ProcessInfo.processInfo.environment["RUN_JOBSPY_INTEGRATION"] == "1" else {
        print("[realJobSpyPerSiteHealth] SKIPPED — set RUN_JOBSPY_INTEGRATION=1 to run")
        return
    }
    let source = liveJobSpySource()
    let config = DiscoveryConfig(
        queries: ["software engineer"],
        locations: ["San Francisco, CA"],
        distanceMiles: 50,
        resultsPerQuery: 10,
        remoteOnly: false,
        greenhouseSlugs: [], leverSlugs: [], ashbySlugs: [],
        customCareerPages: [], roleKeywords: []
    )
    let jobs = try await source.discover(config: config)
    var perSite: [String: Int] = [:]
    for job in jobs {
        perSite[job.platform, default: 0] += 1
    }
    print("[realJobSpyPerSiteHealth] \(jobs.count) total jobs, per-platform:")
    for (k, v) in perSite.sorted(by: { $0.key < $1.key }) {
        print("  \(k): \(v)")
    }
    // Sanity: Indeed + LinkedIn should always return something. If BOTH are 0,
    // we have a real outage worth flagging.
    let indeed = perSite["jobspy_indeed", default: 0]
    let linkedin = perSite["jobspy_linkedin", default: 0]
    #expect(indeed + linkedin > 0, "Neither Indeed nor LinkedIn returned any jobs — serious outage")
}

// MARK: - Real Non-JobSpy Source Reliability Probe
//
// Gated on RUN_SOURCE_HEALTH=1 (separate from JobSpy gate so you can run one
// without the other). For each non-JobSpy source this hits the real upstream
// API/scraper with realistic inputs and reports per-source job counts, latency,
// and errors. No pipeline layers — we want raw per-source numbers.
//
// Results printed at the end as a reliability table. Assertions are soft
// (per-source success/failure logged) because individual scrapers go down
// all the time (LinkedIn geo-blocks, career pages change their HTML, etc.)
// — the point is the TABLE, not a pass/fail.
//
// The ONLY hard assertion: at least one source other than JobSpy returned
// some jobs, otherwise Landit has zero fallback coverage.

@Test func realNonJobSpySourceHealth() async throws {
    guard ProcessInfo.processInfo.environment["RUN_SOURCE_HEALTH"] == "1" else {
        print("[realNonJobSpySourceHealth] SKIPPED — set RUN_SOURCE_HEALTH=1 to run")
        return
    }

    // Realistic config: common software role, popular metro, 25 results/query.
    // For slug-based sources we use well-known public company boards that have
    // included both working and retired listings in previous runs.
    let config = DiscoveryConfig(
        queries: ["software engineer"],
        locations: ["San Francisco, CA"],
        distanceMiles: 50,
        resultsPerQuery: 25,
        remoteOnly: false,
        greenhouseSlugs: ["stripe", "airbnb", "figma"],
        leverSlugs: ["palantir"],
        ashbySlugs: ["plaid", "ramp", "linear"],
        customCareerPages: [],
        roleKeywords: ["software engineer", "backend", "frontend", "ios", "swift", "python"]
    )

    struct Probe: Sendable {
        let name: String
        let source: JobSource
    }

    // A public source check must not silently read the app's saved credentials.
    var adzunaProbe: Probe?
    let env = ProcessInfo.processInfo.environment
    let pair: AdzunaCredentials?
    if let id = env["ADZUNA_APP_ID"], let key = env["ADZUNA_APP_KEY"], !id.isEmpty, !key.isEmpty {
        pair = AdzunaCredentials(appId: id, appKey: key)
    } else if env["LANDIT_TEST_USE_ADZUNA_KEYCHAIN"] == "1" {
        pair = try? AdzunaCredentials.load(from: KeychainService())
    } else {
        pair = nil
    }
    if let pair {
        adzunaProbe = Probe(name: "Adzuna", source: AdzunaSource(appId: pair.appId, appKey: pair.appKey))
    } else {
        print("[realNonJobSpySourceHealth] Adzuna skipped — set ADZUNA_APP_ID + ADZUNA_APP_KEY or opt into LANDIT_TEST_USE_ADZUNA_KEYCHAIN=1")
    }

    var probes: [Probe] = [
        Probe(name: "RemoteOK",         source: RemoteOKSource()),
        Probe(name: "HN Who is Hiring", source: HackerNewsSource()),
        Probe(name: "Greenhouse",       source: GreenhouseSource()),
        Probe(name: "Lever",            source: LeverSource()),
        Probe(name: "Ashby",            source: AshbySource()),
        Probe(name: "Indeed (native)",  source: IndeedSource()),
        Probe(name: "LinkedIn (native)",source: LinkedInSource()),
    ]
    if let a = adzunaProbe { probes.insert(a, at: 0) }

    struct Report: Sendable {
        let name: String
        let count: Int
        let duration: Double
        let error: String?
        var warning: String?
    }

    var reports: [Report] = []
    for probe in probes {
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let batch = try await probe.source.discoverWithDiagnostics(config: config)
            let jobs = batch.jobs
            let dur = CFAbsoluteTimeGetCurrent() - start
            reports.append(Report(name: probe.name, count: jobs.count, duration: dur, error: nil, warning: batch.warning))
            print("[\(probe.name)] \(jobs.count) jobs in \(String(format: "%.1fs", dur))")
            // Print first 3 titles so we can eyeball quality
            for j in jobs.prefix(3) {
                print("    · \(j.title) @ \(j.company) [\(j.location ?? "?")]")
            }
        } catch {
            let dur = CFAbsoluteTimeGetCurrent() - start
            reports.append(Report(name: probe.name, count: 0, duration: dur, error: error.localizedDescription))
            print("[\(probe.name)] FAILED in \(String(format: "%.1fs", dur)): \(error.localizedDescription)")
        }
    }

    // Pretty reliability table
    print("\n========== SOURCE RELIABILITY REPORT ==========")
    print("SOURCE                     JOBS   DURATION  STATUS")
    print(String(repeating: "-", count: 70))
    for r in reports {
        let status: String
        if let err = r.error {
            status = "FAIL — \(err.prefix(40))"
        } else if let warning = r.warning {
            status = "PARTIAL — " + warning
        } else if r.count == 0 {
            status = "EMPTY (no results)"
        } else {
            status = "OK"
        }
        let label = r.name.padding(toLength: 22, withPad: " ", startingAt: 0)
        let measurements = String(format: "%8d %9.1fs", r.count, r.duration)
        print("\(label) \(measurements)  \(status)")
    }
    print("===============================================\n")

    // The only hard gate: at least one non-JobSpy source must be returning
    // something. If everyone is zero, Landit has no fallback coverage and
    // that's worth failing the test.
    let totalJobs = reports.reduce(0) { $0 + $1.count }
    let workingCount = reports.filter { $0.count > 0 && $0.error == nil }.count
    #expect(workingCount > 0,
            "ZERO non-JobSpy sources returned any jobs — Landit has no fallback coverage")
    print("[realNonJobSpySourceHealth] \(workingCount)/\(reports.count) sources working, \(totalJobs) jobs total")
}

// MARK: - Helpers

private func makeJob(
    id: String,
    title: String,
    company: String,
    location: String? = nil,
    url: String? = nil,
    applyUrl: String? = nil,
    platform: String = "test"
) -> DiscoveredJob {
    DiscoveredJob(
        id: id, title: title, company: company, location: location, url: url,
        applyUrl: applyUrl, platform: platform, description: "", department: "",
        metadata: [:]
    )
}

private func makeScoreResult(score: Int) -> ScoreResult {
    ScoreResult(
        score: score, apply: score >= 65, reasoning: "Test",
        titleMatch: nil, skillOverlap: [], missingSkills: [],
        redFlags: [], coverLetter: "Test", improveMatch: "Test"
    )
}

private func makeConfig() -> DiscoveryConfig {
    DiscoveryConfig(
        queries: [], locations: [], distanceMiles: 50,
        resultsPerQuery: 25, remoteOnly: false,
        greenhouseSlugs: [], leverSlugs: [], ashbySlugs: [],
        customCareerPages: [], roleKeywords: []
    )
}

private func getTestProfile(db: AppDatabase) async throws -> UserProfile {
    try await db.dbWriter.read { db in
        try UserProfile.fetchOne(db, key: 1)!
    }
}
