import Foundation
import GRDB
import os
import Testing
@testable import Landit

// The warm-up interview's provider resolver and its wiring into
// OnboardingViewModel (KIN-19). One read-counting fake Keychain and one
// throwaway UserDefaults suite per test, shared by the router and the sources.

/// Keychain fake that counts logical reads.
final class CountingKeychain: KeychainServiceProtocol, Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (store: [String: String](), reads: 0))

    var readCount: Int { state.withLock { $0.reads } }

    func get(_ key: String) throws -> String? {
        state.withLock { s in
            s.reads += 1
            return s.store[key]
        }
    }

    func set(_ value: String, key: String) throws {
        state.withLock { $0.store[key] = value }
    }

    func delete(_ key: String) throws {
        state.withLock { _ = $0.store.removeValue(forKey: key) }
    }
}

@MainActor
@Suite("Onboarding: first interview resolver")
struct FirstInterviewResolverTests {

    private struct Env {
        let keychain: CountingKeychain
        let defaults: UserDefaults
        let router: AIProviderRouter
        let vm: OnboardingViewModel
    }

    private func makeEnv(reachable: Set<AIProvider> = []) throws -> Env {
        let keychain = CountingKeychain()
        let defaults = try #require(UserDefaults(suiteName: "first-interview-\(UUID().uuidString)"))
        let router = AIProviderRouter(keychain: keychain, defaults: defaults)
        var sources = FirstInterviewProviderSources.live(router: router, keychain: keychain, defaults: defaults)
        sources.isReachable = { reachable.contains($0) }
        let vm = OnboardingViewModel()
        vm.providerSources = sources
        return Env(keychain: keychain, defaults: defaults, router: router, vm: vm)
    }

    /// Sources whose only provider is `client` (no Keychain, no network).
    private static func stubSources(_ client: AIClientProtocol) -> FirstInterviewProviderSources {
        FirstInterviewProviderSources(
            configuredCloud: { [client.provider] },
            explicitSmartProvider: { nil },
            explicitLocal: { [] },
            smartModelID: { _ in "stub-model" },
            makeCloud: { _ in client },
            isReachable: { _ in false }
        )
    }

    // MARK: 14. Nothing configured

    @Test func keyValidationOnlyAppliesToTheTestedDraft() {
        let vm = OnboardingViewModel()
        vm.apiKeys[.gemini] = " \n\t"
        #expect(!vm.hasAtLeastOneKey)
        let draft = UUID().uuidString
        vm.apiKeys[.gemini] = " \(draft)\n"
        #expect(vm.draftKey(for: .gemini) == draft)
        vm.keyValidation[.gemini] = .testing
        vm.finishKeyTest(.valid, for: .gemini, testedKey: UUID().uuidString)
        #expect(vm.keyValidation[.gemini] == .testing)
        vm.finishKeyTest(.valid, for: .gemini, testedKey: draft)
        #expect(vm.keyValidation[.gemini] == .valid)
    }

    @Test func emptyEverythingResolvesToNilWithoutKeychain() async throws {
        let env = try makeEnv()
        #expect(await env.vm.resolveFirstInterviewClient() == nil)

        let db = try AppDatabase.makeEmpty()
        env.vm.makeDatabase = { db }
        env.vm.ensureFirstInterview()
        let interview = try #require(env.vm.firstInterview)
        await interview.run()
        #expect(interview.phase == .unavailable(.noProvider))
        #expect(env.keychain.readCount == 0)
    }

    // MARK: 15. Local pick unreachable → typed key

    @Test func unreachableLocalPickFallsBackToTypedKey() async throws {
        let env = try makeEnv()
        env.vm.localAISelection = LocalAIDetectionChoice(provider: .ollama, modelID: "qwen3:4b")
        env.vm.apiKeys[.groq] = " gsk_test "
        let resolved = try #require(await env.vm.resolveFirstInterviewClient())
        #expect(resolved.client.provider == .groq)
        #expect(resolved.client is ThinkStrippingClient)
        #expect(resolved.modelID == AIProvider.groq.defaultModel(for: .smart)?.id)
        #expect(env.keychain.readCount == 0)
    }

    // MARK: 16. Local pick reachable wins

    @Test func reachableLocalPickWins() async throws {
        let env = try makeEnv(reachable: [.ollama])
        env.vm.localAISelection = LocalAIDetectionChoice(provider: .ollama, modelID: "qwen3:4b")
        env.vm.apiKeys[.groq] = "gsk_test"
        let resolved = try #require(await env.vm.resolveFirstInterviewClient())
        #expect(resolved.client.provider == .ollama)
        #expect(resolved.modelID == "qwen3:4b")
        #expect((resolved.client as? ThinkStrippingClient)?.noThink == true)
        #expect(env.keychain.readCount == 0)
    }

    // MARK: 17. Stored provider

    @Test func storedProviderCostsOneKeychainRead() async throws {
        let env = try makeEnv()
        KeychainService.setProviderConfigured(.anthropic, configured: true, defaults: env.defaults)
        try env.keychain.setAPIKey("sk-ant-test", for: .anthropic)
        let resolved = try #require(await env.vm.resolveFirstInterviewClient())
        #expect(resolved.client.provider == .anthropic)
        #expect(resolved.modelID == env.router.model(provider: .anthropic, tier: .smart).id)
        #expect(env.keychain.readCount == 1)
    }

    @Test func explicitSmartProviderIsPreferred() async throws {
        let env = try makeEnv()
        KeychainService.setProviderConfigured(.anthropic, configured: true, defaults: env.defaults)
        KeychainService.setProviderConfigured(.openai, configured: true, defaults: env.defaults)
        try env.keychain.setAPIKey("sk-ant-test", for: .anthropic)
        try env.keychain.setAPIKey("sk-test", for: .openai)
        env.router.setProvider(.openai, for: .smart)
        #expect(env.router.explicitProvider(for: .smart) == .openai)

        let resolved = try #require(await env.vm.resolveFirstInterviewClient())
        #expect(resolved.client.provider == .openai)
        #expect(env.keychain.readCount == 1)
    }

    @Test func unlistedKeychainEntryIsNeverProbed() async throws {
        let env = try makeEnv()
        try env.keychain.setAPIKey("sk-ant-test", for: .anthropic)
        #expect(await env.vm.resolveFirstInterviewClient() == nil)
        #expect(env.keychain.readCount == 0)
    }

    // MARK: 24. Explicit local routing (c1)

    @Test func explicitLocalRoutingUsedWhenReachable() async throws {
        let env = try makeEnv(reachable: [.ollama])
        env.router.routeAllFeatures(to: .ollama, modelID: "llama3.2:3b")
        let resolved = try #require(await env.vm.resolveFirstInterviewClient())
        #expect(resolved.client.provider == .ollama)
        #expect(resolved.modelID == env.router.model(provider: .ollama, tier: .smart).id)
        #expect(env.keychain.readCount == 0)

        let down = try makeEnv()
        down.router.routeAllFeatures(to: .ollama, modelID: "llama3.2:3b")
        #expect(await down.vm.resolveFirstInterviewClient() == nil)
        #expect(down.keychain.readCount == 0)
    }

    // MARK: 18. ensureFirstInterview keeps or replaces the view model

    @Test func ensureFirstInterviewKeepsScoredRunAndReplacesOnChange() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .reply(ScriptedAIClient.feedbackJSON(80)),
        ])
        let vm = OnboardingViewModel()
        let db = try AppDatabase.makeEmpty()
        vm.makeDatabase = { db }
        vm.providerSources = Self.stubSources(stub)
        vm.firstName = "Ada"
        vm.targetRoles = "Data Analyst, Data Scientist"

        vm.ensureFirstInterview()
        let first = try #require(vm.firstInterview)
        #expect(first.role == "Data Analyst")
        await first.run()
        for text in ["a1", "a2", "a3"] {
            first.inputText = text
            await first.submitAnswer()
        }
        #expect(first.phase == .scored)

        // Back and forward with nothing changed keeps the scored run.
        vm.goBack()
        vm.advance()
        vm.ensureFirstInterview()
        #expect(vm.firstInterview === first)
        #expect(first.phase == .scored)

        // A role change replaces it.
        vm.targetRoles = "Product Manager"
        vm.ensureFirstInterview()
        let second = try #require(vm.firstInterview)
        #expect(second !== first)
        #expect(second.role == "Product Manager")

        // A typed key changes the fingerprint, which never holds the key.
        let typedValue = "onboarding-test-input"
        vm.apiKeys[.openai] = typedValue
        vm.ensureFirstInterview()
        #expect(vm.firstInterview !== second)
        let inputs = try #require(vm.firstInterviewInputs)
        #expect(!String(describing: inputs).contains(typedValue))
        #expect(inputs.providers == [.typedKey(.openai, digest: FirstInterviewInputs.digest(typedValue))])
    }

    // MARK: Finish saves after the seeder; Skip saves nothing

    @Test func finishSavesWarmUpAfterSampleDataSeed() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .reply(ScriptedAIClient.feedbackJSON(83)),
        ])
        let vm = OnboardingViewModel()
        let db = try AppDatabase.makeEmpty()
        vm.makeDatabase = { db }
        vm.providerSources = Self.stubSources(stub)
        vm.firstName = "Ada"
        vm.seedSampleData = true

        vm.ensureFirstInterview()
        let interview = try #require(vm.firstInterview)
        await interview.run()
        for text in ["a1", "a2", "a3"] {
            interview.inputText = text
            await interview.submitAnswer()
        }
        #expect(interview.phase == .scored)

        #expect(await vm.commitFinish(.finish))
        let (warmUps, total) = try await db.dbWriter.read { db in
            (try InterviewSession.filter(Column("templateId") == FirstInterviewViewModel.templateId).fetchAll(db),
             try InterviewSession.fetchCount(db))
        }
        #expect(warmUps.count == 1)
        #expect(warmUps.first?.overallScore == 83)
        // The seeder ran first, so sample sessions exist alongside the warm-up.
        #expect(total > 1)
        #expect(try await db.dbWriter.read { try AnonymousSignal.fetchCount($0) } == 0)
    }

    @Test func skipAfterScoringSavesNothing() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .reply(ScriptedAIClient.feedbackJSON(83)),
        ])
        let vm = OnboardingViewModel()
        let db = try AppDatabase.makeEmpty()
        vm.makeDatabase = { db }
        vm.providerSources = Self.stubSources(stub)
        vm.firstName = "Ada"
        vm.seedSampleData = false

        vm.ensureFirstInterview()
        let interview = try #require(vm.firstInterview)
        await interview.run()
        for text in ["a1", "a2", "a3"] {
            interview.inputText = text
            await interview.submitAnswer()
        }
        #expect(await vm.commitFinish(.skip))
        #expect(interview.discarded)
        #expect(try await SessionStore(database: db).count() == 0)
    }

    // MARK: 23. Skip with a failing finish keeps the interview usable

    @Test func skipWithFailingFinishKeepsInterviewUsable() async throws {
        let vm = OnboardingViewModel()
        let db = try AppDatabase.makeEmpty()
        // No profile row → finish fails at step 1.
        try await db.dbWriter.write { try $0.execute(sql: "DELETE FROM userProfile") }
        vm.makeDatabase = { db }
        vm.providerSources = Self.stubSources(ScriptedAIClient())
        vm.firstName = "Ada"
        vm.seedSampleData = false

        vm.ensureFirstInterview()
        let interview = try #require(vm.firstInterview)
        #expect(await vm.commitFinish(.skip) == false)
        #expect(!interview.discarded)

        await interview.run()
        #expect(interview.phase == .asking(0))
    }
}
