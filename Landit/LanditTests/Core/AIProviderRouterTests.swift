import Foundation
import Testing
@testable import Landit

@Test @MainActor func routerDefaultsToCorrectProviders() throws {
    let suite = "LanditTests.Router.defaults"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }

    // No explicit tier choice and a cloud key: the keyed cloud provider serves both tiers.
    let keychain = MockKeychainService()
    try keychain.setAPIKey("AI-test", for: .gemini)
    let router = AIProviderRouter(keychain: keychain, defaults: defaults)
    #expect(router.provider(for: .fast) == .gemini)
    #expect(router.provider(for: .smart) == .gemini)
    // Live is always Gemini, hard-coded.
    #expect(router.provider(for: .live) == .gemini)

    // No key at all: falls back to a local provider (the router now reads the
    // injected keychain instead of the real one).
    let keyless = AIProviderRouter(keychain: MockKeychainService(), defaults: defaults)
    #expect(AIProvider.localProviders.contains(keyless.provider(for: .fast)))
    #expect(keyless.provider(for: .live) == .gemini)
}

@Test @MainActor func routerSetsCustomProvider() {
    let keychain = MockKeychainService()
    let router = AIProviderRouter(keychain: keychain)

    router.setProvider(.openai, for: .fast)
    #expect(router.provider(for: .fast) == .openai)
}

@Test @MainActor func routerChecksConfiguredProviders() throws {
    let keychain = MockKeychainService()
    try keychain.set("test-key", key: "api_key_gemini")

    let router = AIProviderRouter(keychain: keychain)
    #expect(router.isConfigured(.gemini))
    #expect(!router.isConfigured(.openai))
}

@Test func keychainServiceRoundTrip() throws {
    let keychain = MockKeychainService()

    try keychain.setAPIKey("sk-ant-test123", for: .anthropic)
    let retrieved = try keychain.getAPIKey(for: .anthropic)
    #expect(retrieved == "sk-ant-test123")

    try keychain.deleteAPIKey(for: .anthropic)
    let deleted = try keychain.getAPIKey(for: .anthropic)
    #expect(deleted == nil)
}

@Test func keychainProviderMetadataRoundTrip() {
    let defaults = UserDefaults(suiteName: "LanditTests.KeychainProviderMetadata")!
    defaults.removePersistentDomain(forName: "LanditTests.KeychainProviderMetadata")
    defer { defaults.removePersistentDomain(forName: "LanditTests.KeychainProviderMetadata") }

    #expect(KeychainService.configuredProviders(defaults: defaults).isEmpty)

    KeychainService.setProviderConfigured(.gemini, configured: true, defaults: defaults)
    KeychainService.setProviderConfigured(.openai, configured: true, defaults: defaults)
    #expect(KeychainService.configuredProviders(defaults: defaults) == [.gemini, .openai])

    KeychainService.setProviderConfigured(.gemini, configured: false, defaults: defaults)
    #expect(KeychainService.configuredProviders(defaults: defaults) == [.openai])
}

@Test func keychainDialogUsesHumanReadableContext() {
    #expect(KeychainService.serviceIdentifier == "Landit API Credentials")
    #expect(KeychainService.legacyServiceIdentifier == "com.landit.app")

    let prompt = KeychainService.operationPrompt(for: .openai, action: "retrieving")
    #expect(prompt.contains("OpenAI API key"))
    #expect(prompt.contains("macOS Keychain"))
    #expect(prompt.contains("used only for the selected Landit feature"))
}

@MainActor @Test func aiProviderModels() {
    #expect(!AIProvider.gemini.models.isEmpty)
    #expect(!AIProvider.openai.models.isEmpty)
    #expect(!AIProvider.anthropic.models.isEmpty)
    #expect(!AIProvider.groq.models.isEmpty)
}

@Test func aiProviderLiveVoiceSupport() {
    #expect(AIProvider.gemini.supportsLiveVoice)
    #expect(!AIProvider.openai.supportsLiveVoice)
    #expect(!AIProvider.anthropic.supportsLiveVoice)
}

@Test func applicationStatusTransitions() {
    #expect(ApplicationStatus.discovered.canTransition(to: .matched))
    #expect(ApplicationStatus.discovered.canTransition(to: .skipped))
    #expect(!ApplicationStatus.discovered.canTransition(to: .offer))
    // A user may confirm an application directly from discovery without an
    // optional AI matching pass.
    #expect(ApplicationStatus.discovered.canTransition(to: .applied))

    #expect(ApplicationStatus.matched.canTransition(to: .applied))
    #expect(!ApplicationStatus.matched.canTransition(to: .offer))

    #expect(ApplicationStatus.applied.canTransition(to: .interviewing))
    #expect(ApplicationStatus.applied.canTransition(to: .rejected))
    #expect(!ApplicationStatus.applied.canTransition(to: .discovered))

    #expect(ApplicationStatus.interviewing.canTransition(to: .offer))
    #expect(ApplicationStatus.interviewing.canTransition(to: .rejected))

    #expect(ApplicationStatus.archived.allowedTransitions.isEmpty)
}

// MARK: - Local routing

/// Router tests that need local models in `ModelRegistryService.shared`
/// (the router and `AIProvider.models` read the shared registry).
///
/// Every test is a synchronous `@MainActor` body: it snapshots the shared
/// registry's local entries, seeds them, and restores them in a `defer`, with
/// no `await` in between, so no other test can observe the seeded state.
/// Seeding `.shared` writes `ai.modelRegistry.v2` to the test process's
/// `UserDefaults.standard`; the restore writes the original value back.
@Suite(.serialized) @MainActor
struct AIProviderRouterLocalRoutingTests {

    private func fetched(_ ids: [String]) -> [FetchedModel] {
        ids.map { FetchedModel(id: $0, displayName: $0, description: nil,
                               inputTokenLimit: nil, outputTokenLimit: nil) }
    }

    /// Runs `body` with `.ollama` seeded verbatim (nil = no cache) and
    /// `.lmStudio` empty, plus a router on a throwaway defaults suite.
    private func withLocalModels(_ ollama: [String]?, suite: String,
                                 keychain: any KeychainServiceProtocol = MockKeychainService(),
                                 _ body: (AIProviderRouter, UserDefaults) throws -> Void) rethrows {
        let registry = ModelRegistryService.shared
        let savedOllama = registry.fetchedModels[.ollama]
        let savedLMStudio = registry.fetchedModels[.lmStudio]
        let name = "LanditTests.Router.\(suite)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer {
            registry.restoreFetchedModels(savedOllama, for: .ollama)
            registry.restoreFetchedModels(savedLMStudio, for: .lmStudio)
            defaults.removePersistentDomain(forName: name)
        }
        registry.restoreFetchedModels(ollama.map(fetched), for: .ollama)
        registry.restoreFetchedModels(nil, for: .lmStudio)
        try body(AIProviderRouter(keychain: keychain, defaults: defaults), defaults)
    }

    private let textFeatures = AIFeature.allCases.filter { $0.tier != .live }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LANDIT_TEST_OLLAMA_MODEL"] != nil))
    func liveInstalledLocalChoice() async throws {
        let id = try #require(ProcessInfo.processInfo.environment["LANDIT_TEST_OLLAMA_MODEL"])
        let suite = "LanditTests.Router.liveProbe"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = LocalAIProbe(registry: ModelRegistryService(defaults: defaults))
        await probe.probe()
        let installed = try #require(probe.detection(for: .ollama)?.models)
        let choice = LocalAIDetectionChoice(provider: .ollama, modelID: id)
        try #require(probe.choices.contains(choice))
        let keys = NoLocalCredentials()
        try withLocalModels(installed, suite: "liveSelection", keychain: keys) { router, settings in
            try #require(probe.selectForText(choice, router: router))
            let restored = AIProviderRouter(keychain: keys, defaults: settings)
            #expect(restored.localTextChoice == choice)
            for feature in textFeatures {
                let route = try #require(AIClientFactory.client(for: feature, router: restored, keychain: keys))
                #expect(route.client.provider == .ollama)
                #expect(route.modelID == id)
            }
            #expect(restored.provider(for: .live) == .gemini)
            print("Local picker restored \(textFeatures.count) text routes from \(installed.count) installed chat models")
        }
    }

    // I [S14]: legacy cache with an embedding model first.
    @Test func localModelSkipsEmbeddingModels() {
        withLocalModels(["nomic-embed-text", "llama3.2:latest"], suite: "I") { router, _ in
            #expect(router.model(provider: .ollama, tier: .fast).id == "llama3.2:latest")
            #expect(router.model(provider: .ollama, tier: .smart).id == "llama3.2:latest")
        }
    }

    // Uninstalled built-in default stored by setProvider(_:for: tier) -> best installed.
    @Test func uninstalledStoredModelFallsBackToBestInstalled() {
        withLocalModels(["gemma3:270m", "mistral:7b", "qwen3:4b-instruct"], suite: "fallback") { router, _ in
            router.setProvider(.ollama, for: .fast)  // stores built-in qwen3:4b, not installed
            #expect(router.resolve(feature: .scoring).provider == .ollama)
            #expect(router.resolve(feature: .scoring).model.id == "qwen3:4b-instruct")
        }
    }

    // A feature-level pick that is no longer installed falls back to best installed.
    @Test func uninstalledFeatureModelFallsBackToBestInstalled() {
        withLocalModels(["mistral:7b", "llama3.2:latest"], suite: "feature") { router, _ in
            let gone = AIModel(id: "gone:7b", name: "Gone", tier: .smart, costHint: "Free", qualityHint: "")
            router.setModel(gone, for: .coverLetter, provider: .ollama)
            #expect(router.resolve(feature: .coverLetter) == (.ollama, "llama3.2:latest"))
        }
    }

    // A stored id inferred as another tier is still used [R1].
    @Test func storedLocalModelIsUsedForEitherTier() {
        withLocalModels(["qwen2.5:32b", "llama3.2:latest"], suite: "tier") { router, _ in
            router.setProvider(.ollama, for: .fast)
            let smart = AIProvider.ollama.models.first { $0.id == "qwen2.5:32b" }!
            #expect(smart.tier == .smart)
            router.setModel(smart, for: .ollama, tier: .smart)
            // .fast has the built-in qwen3:4b stored (not installed); the stored
            // .smart id is installed, so it wins over `best`.
            #expect(router.model(provider: .ollama, tier: .fast).id == "qwen2.5:32b")
        }
    }

    // E-like [R4]: explicit local tier routing survives an empty cache even with a cloud key.
    @Test func explicitLocalRoutingSurvivesEmptyCache() throws {
        let keychain = MockKeychainService()
        try keychain.setAPIKey("sk-test", for: .openai)
        withLocalModels(nil, suite: "empty", keychain: keychain) { router, _ in
            router.setProvider(.ollama, for: .smart)
            #expect(router.resolve(feature: .coverLetter).provider == .ollama)
            // No explicit routing for .fast: the keyed cloud provider serves it.
            #expect(router.resolve(feature: .scoring).provider == .openai)
        }
    }
}

/// `resolve()` returns a tuple; compare it to (provider, model id).
private func == (lhs: (provider: AIProvider, model: AIModel), rhs: (AIProvider, String)) -> Bool {
    lhs.provider == rhs.0 && lhs.model.id == rhs.1
}

// MARK: - Route everything local

extension AIProviderRouterLocalRoutingTests {

    // A [R1, S15]
    @Test func routeAllFeaturesSendsEveryTextFeatureLocal() {
        withLocalModels(["llama3.2:latest", "mistral:7b"], suite: "A") { router, defaults in
            router.routeAllFeatures(to: .ollama, modelID: "llama3.2:latest")
            for feature in textFeatures {
                #expect(router.resolve(feature: feature) == (.ollama, "llama3.2:latest"), "\(feature)")
            }
            #expect(router.resolve(feature: .interviewer).provider == .gemini)
            #expect(router.hasAnyLocalRouting)
            let stored = defaults.dictionary(forKey: "ai.router.providerTierModel.v1") as? [String: String]
            #expect(stored?["ollama:fast"] == "llama3.2:latest")
            #expect(stored?["ollama:smart"] == "llama3.2:latest")

            let reloaded = AIProviderRouter(keychain: MockKeychainService(), defaults: defaults)
            #expect(reloaded.resolve(feature: .scoring) == (.ollama, "llama3.2:latest"))
            #expect(reloaded.resolve(feature: .coverLetter) == (.ollama, "llama3.2:latest"))
        }
    }

    // B [R1]: "Use Default" keeps the chosen local model.
    @Test func useDefaultAfterRoutingKeepsChosenModel() {
        withLocalModels(["mistral:7b", "llama3.2:latest"], suite: "B") { router, _ in
            router.routeAllFeatures(to: .ollama, modelID: "mistral:7b")
            router.setProvider(nil, for: .coverLetter)
            #expect(router.resolve(feature: .coverLetter) == (.ollama, "mistral:7b"))
        }
    }

    // C [R1]: an id inferred as .smart still serves .fast features.
    @Test func smartLocalModelServesFastFeatures() {
        withLocalModels(["qwen2.5:32b"], suite: "C") { router, _ in
            router.routeAllFeatures(to: .ollama, modelID: "qwen2.5:32b")
            #expect(router.resolve(feature: .scoring) == (.ollama, "qwen2.5:32b"))
            router.setProvider(nil, for: .scoring)
            #expect(router.resolve(feature: .scoring) == (.ollama, "qwen2.5:32b"))
        }
    }

    // D [R5, S3]: chosen model deleted -> best of what remains, never the embedding model.
    @Test func deletedChosenModelFallsBackToBest() {
        withLocalModels(["llama3.2:latest"], suite: "D") { router, _ in
            router.routeAllFeatures(to: .ollama, modelID: "llama3.2:latest")
            ModelRegistryService.shared.restoreFetchedModels(
                fetched(["nomic-embed-text", "qwen3:4b-instruct"]), for: .ollama)
            #expect(router.resolve(feature: .coverLetter) == (.ollama, "qwen3:4b-instruct"))
            #expect(router.resolve(feature: .scoring) == (.ollama, "qwen3:4b-instruct"))
        }
    }

    // E [R4]: cache lost and a cloud key exists -> stays local with the chosen id.
    @Test func routedLocalSurvivesCacheLossWithCloudKey() throws {
        let keychain = MockKeychainService()
        try keychain.setAPIKey("sk-test", for: .openai)
        withLocalModels(["llama3.2:latest"], suite: "E", keychain: keychain) { router, _ in
            router.routeAllFeatures(to: .ollama, modelID: "llama3.2:latest")
            ModelRegistryService.shared.restoreFetchedModels(nil, for: .ollama)
            #expect(router.resolve(feature: .coverLetter) == (.ollama, "llama3.2:latest"))
            #expect(router.resolve(feature: .scoring) == (.ollama, "llama3.2:latest"))
        }
    }

    // F [S1, S13]: contract analysis pinned to the keyed cloud provider.
    @Test func contractAnalysisCanBePinnedToCloud() throws {
        let keychain = MockKeychainService()
        try keychain.setAPIKey("sk-test", for: .openai)
        let smart = AIProvider.openai.defaultModel(for: .smart)!.id
        withLocalModels(["llama3.2:latest"], suite: "F", keychain: keychain) { router, _ in
            router.routeAllFeatures(to: .ollama, modelID: "llama3.2:latest",
                                    cloudOverrides: [.contractAnalysis: CloudOverride(provider: .openai, modelID: smart)])
            #expect(router.resolve(feature: .contractAnalysis) == (.openai, smart))
            #expect(router.resolve(feature: .coverLetter) == (.ollama, "llama3.2:latest"))

            // G [S1]: "Use Default" on Contract Review follows the global (local) routing.
            router.setProvider(nil, for: .contractAnalysis)
            #expect(router.resolve(feature: .contractAnalysis) == (.ollama, "llama3.2:latest"))
        }
    }

    // H [S5]: one click back to cloud.
    @Test func clearLocalRoutingReturnsToCloud() throws {
        let keychain = MockKeychainService()
        try keychain.setAPIKey("sk-test", for: .openai)
        withLocalModels(["llama3.2:latest"], suite: "H", keychain: keychain) { router, _ in
            router.routeAllFeatures(to: .ollama, modelID: "llama3.2:latest")
            ModelRegistryService.shared.restoreFetchedModels(nil, for: .ollama)
            router.clearLocalRouting()
            #expect(!router.hasAnyLocalRouting)
            for feature in textFeatures {
                #expect(router.resolve(feature: feature).provider == .openai, "\(feature)")
            }
            #expect(router.resolve(feature: .interviewer).provider == .gemini)
        }
    }

    @Test func clearLocalRoutingKeepsCloudPins() {
        withLocalModels(["llama3.2:latest"], suite: "H2") { router, _ in
            router.routeAllFeatures(to: .ollama, modelID: "llama3.2:latest",
                                    cloudOverrides: [.contractAnalysis: CloudOverride(provider: .openai, modelID: "gpt-5.4")])
            router.clearLocalRouting()
            #expect(router.featureProvider[.contractAnalysis] == .openai)
            #expect(router.featureProvider[.coverLetter] == nil)
        }
    }
}

private struct NoLocalCredentials: KeychainServiceProtocol {
    func get(_ key: String) throws -> String? {
        Issue.record("Local selection read a credential")
        return nil
    }
    func set(_ value: String, key: String) throws { Issue.record("Local selection wrote a credential") }
    func delete(_ key: String) throws { Issue.record("Local selection removed a credential") }
}
