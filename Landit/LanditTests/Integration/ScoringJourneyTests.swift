import Foundation
import Testing
@testable import Landit

@Suite struct ScoringJourneyTests {
    private let settings = DiscoveryConfig(queries: [], locations: [], distanceMiles: 10, resultsPerQuery: 10,
                                            remoteOnly: false, greenhouseSlugs: [], leverSlugs: [], ashbySlugs: [],
                                            customCareerPages: [], roleKeywords: [])

    private func pipeline(store: ApplicationStore, client: AIClientProtocol, model: String = "fixture") async throws -> DiscoveryPipeline {
        var profile = try #require(try await ProfileStore(database: store.database).fetch())
        profile.minMatchScore = 70
        profile.targetRoles = JSONStringArray(value: ["Mac Engineer"])
        profile.skillsPrimary = JSONStringArray(value: ["Swift", "SQLite"])
        let posting = DiscoveredJob(id: "local-job", title: "Mac Engineer", company: "Example", platform: "fixture",
                                    description: "Develop Mac applications with Swift and SQLite.", department: "Engineering", metadata: [:])
        return DiscoveryPipeline(sources: [MockJobSource(name: "Fixture", jobs: [posting])],
                                 scorer: JobScorer(aiClient: client, modelID: model), store: store, profile: profile)
    }

    private func reply(_ score: Int) -> String {
        #"{"score":\#(score),"apply":true,"reasoning":"Fixture","skill_overlap":[],"missing_skills":[],"red_flags":[],"cover_letter":"","improve_match":""}"#
    }

    @Test func scoringUsesThresholdAndRejectsImpossibleValues() async throws {
        for score in [69, 70, 101] {
            let store = ApplicationStore(database: try AppDatabase.makeEmpty())
            let client = ScriptedAIClient([.reply(reply(score))])
            let search = try await pipeline(store: store, client: client)
            let run = await search.run(config: settings)
            let job = try #require(try await store.fetch(id: "local-job"))
            #expect(run.saved == 1)
            if score > 100 {
                #expect(run.scored == 0)
                #expect(job.status == "discovered")
            } else {
                #expect(run.scored == 1)
                #expect(job.matchScore == score)
                #expect(job.status == (score < 70 ? "skipped" : "matched"))
            }
        }
    }

    @Test func scoreArrivingAfterApplicationCannotReplaceUserProgress() async throws {
        let store = ApplicationStore(database: try AppDatabase.makeEmpty())
        let client = ScriptedAIClient([.suspend(id: 1)])
        let search = try await pipeline(store: store, client: client)
        let task = Task { await search.run(config: settings) }
        await client.waitForCalls(1)
        do {
            try await store.updateStatus(id: "local-job", status: .applied)
        } catch {
            client.resume(id: 1, reply: reply(82))
            throw error
        }
        client.resume(id: 1, reply: reply(82))
        let run = await task.value
        let job = try #require(try await store.fetch(id: "local-job"))
        #expect(job.status == "applied")
        #expect(job.followUpDate != nil)
        #expect(job.matchScore == nil)
        #expect(run.scored == 0)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LANDIT_TEST_OLLAMA_MODEL"] != nil))
    func localModelScoresDiscoveredJobAndPersistsDecision() async throws {
        let model = try #require(ProcessInfo.processInfo.environment["LANDIT_TEST_OLLAMA_MODEL"])
        try #require(await OllamaClient.listModels().contains(model))
        let store = ApplicationStore(database: try AppDatabase.makeEmpty())
        let search = try await pipeline(store: store, client: OllamaClient(), model: model)
        let run = await search.run(config: settings)
        try #require(run.scored == 1)
        let job = try #require(try await store.fetch(id: "local-job"))
        let score = try #require(job.matchScore)
        #expect((0...100).contains(score))
        #expect(job.status == (score >= 70 ? "matched" : "skipped"))
        print("Local job scorer returned \(score) and saved status \(job.status)")
    }
}
