import Foundation
import Testing
@testable import Landit

private func searchConfig(_ roles: [String] = ["Software Engineer"],
                          locations: [String] = ["San Francisco, CA"]) -> DiscoveryConfig {
    DiscoveryConfig(queries: roles, locations: locations, distanceMiles: 50, resultsPerQuery: 25,
                    remoteOnly: false, greenhouseSlugs: [], leverSlugs: [], ashbySlugs: [],
                    customCareerPages: [], roleKeywords: [])
}

@Suite struct CrossSourceDiscoveryTests {
    @Test func noPythonProbeByDefaultAndOptInPersists() async throws {
        let suite = "Landit.SourceTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var selection = DiscoverySources(defaults: defaults)
        let ready = await selection.jobSpyReady { Issue.record("Disabled JobSpy probed Python"); return true }
        #expect(!ready)
        selection.jobSpy = true
        selection.save(to: defaults)
        let restored = DiscoverySources(defaults: defaults)
        #expect(restored == selection)
        for scheduled in [false, true] {
            let sources = restored.keyless(config: searchConfig(), scheduled: scheduled, jobSpyReady: true)
            #expect(sources.filter { $0 is JobSpySource }.count == 1)
            let missing = restored.keyless(config: searchConfig(), scheduled: scheduled, jobSpyReady: false)
            #expect(!missing.contains { $0 is JobSpySource })
            #expect(missing.contains { $0 is IndeedSource })
        }
    }

    private var board: MockJobSource {
        let job = DiscoveredJob(id: "board_71", title: "Software Engineer", company: "Sample",
                                location: "Remote", url: "https://jobs.ashbyhq.com/sample/71/application?utm_source=board",
                                platform: "greenhouse", description: "", department: "", metadata: [:])
        return MockJobSource(name: "Greenhouse", jobs: [job])
    }

    @Test func remoteOnlyAppliesAcrossTheMergeAndPrefersAnExplicitRemoteMatch() async throws {
        var onsite = DiscoveredJob(id: "onsite", title: "Software Engineer", company: "Sample",
                                   location: "Onsite only", url: "https://jobs.ashbyhq.com/sample/71",
                                   platform: "ashby", description: "Remote interviews", department: "", metadata: [:])
        var unknown = onsite
        unknown.id = "unknown"
        unknown.location = nil
        unknown.url = nil
        unknown.platform = "hackernews"
        var denied = unknown
        denied.id = "denied"
        denied.location = "Not remote"
        var explicit = unknown
        explicit.id = "wfh"
        explicit.location = "WFH"
        var tagged = unknown
        tagged.id = "tagged"
        tagged.platform = "jobspy_linkedin"
        tagged.metadata["remote"] = "true"
        onsite.metadata["remote"] = "false"
        let feed = MockJobSource(name: "Board", jobs: [onsite, unknown, denied, explicit, tagged])
        for useToggle in [true, false] {
            let db = try AppDatabase.makeEmpty()
            let store = ApplicationStore(database: db)
            let profile = try #require(try await ProfileStore(database: db).fetch())
            var config = searchConfig(["Remote"], locations: useToggle ? [] : ["Remote"])
            config.remoteOnly = useToggle
            let pipeline = DiscoveryPipeline(sources: [feed, board], scorer: nil, store: store, profile: profile)
            let result = await pipeline.run(config: config)
            #expect(result.total == 6 && result.saved == 3)
            #expect(try await Set(store.fetchAll().map(\.id)) == ["board_71", "wfh", "tagged"])
        }
    }

    @Test func mergeAndSwitchProvidersWithoutDuplicatingApplications() async throws {
        let jobSpy = JobSpySource(pythonPath: #filePath, scriptPath: #filePath, processExecutor: { _,_,_ in
            Data(#"{"jobs":[{"title":"Software Engineer","company_name":"Sample","job_url":"https://www.linkedin.com/jobs/view/123","job_url_direct":"https://jobs.ashbyhq.com/sample/71","_landit_site":"linkedin"}],"warnings":["private query"]}"#.utf8)
        })
        for first in [[board as JobSource], [jobSpy as JobSource], [board, jobSpy]] {
            let db = try AppDatabase.makeEmpty()
            let store = ApplicationStore(database: db)
            let profile = try #require(try await ProfileStore(database: db).fetch())
            let pipeline = DiscoveryPipeline(sources: first, scorer: nil, store: store, profile: profile)
            let run = await pipeline.run(config: searchConfig())
            #expect(run.saved == 1)
            let original = try #require(try await store.fetchAll().first)
            try await store.updateStatus(id: original.id, status: .applied)
            for next in [[jobSpy, board] as [JobSource], [board], [jobSpy]] {
                let repeated = DiscoveryPipeline(sources: next, scorer: nil, store: store, profile: profile)
                let result = await repeated.run(config: searchConfig())
                #expect(result.saved == 0)
                #expect(!result.sourceResults.contains { $0.errorMessage?.contains("private") == true })
                if next.count == 2 {
                    #expect(result.total == 2)
                    #expect(result.funnel.afterDedup == 1)
                    #expect(result.sourceResults.contains { $0.status == .partial })
                }
            }
            #expect(try await store.count() == 1)
            #expect(try await store.fetch(id: original.id)?.status == "applied")
        }
    }
}
