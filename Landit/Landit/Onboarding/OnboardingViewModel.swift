import CryptoKit
import Foundation
import Observation

// MARK: - Step Definition

enum OnboardingStep: Int, CaseIterable {
    case welcome = 0
    case profile
    case aiSetup
    case notifications
    case firstInterview
}

/// How the last step ends onboarding: Skip never saves the warm-up interview.
enum FinishIntent: Identifiable, Equatable {
    case skip
    case finish

    var id: Self { self }
}

/// What the warm-up interview depends on. A change replaces its view model.
/// Never holds a raw API key: typed keys are reduced to a short SHA-256 digest.
struct FirstInterviewInputs: Equatable {
    enum ProviderFingerprint: Equatable {
        case local(AIProvider, modelID: String)
        case typedKey(AIProvider, digest: String)
        case stored
    }

    let role: String
    let targetRoles: [String]
    let firstName: String
    let lastName: String
    let providers: [ProviderFingerprint]

    static func digest(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
            .prefix(16)
            .description
    }
}

// MARK: - Key validation

/// Per-provider key check state on the AI step.
enum KeyValidation: Equatable {
    case idle
    case testing
    case valid
    case invalid(String)
}

// MARK: - ViewModel

@MainActor @Observable
final class OnboardingViewModel {

    // Navigation
    var step: OnboardingStep = .welcome
    var isSaving = false

    // Profile
    var firstName = ""
    var lastName = ""
    var email = ""
    var location = ""
    var targetRoles = ""

    // AI Keys — one slot per provider
    var apiKeys: [AIProvider: String] = {
        var d: [AIProvider: String] = [:]
        for p in AIProvider.cloudProviders { d[p] = "" }
        return d
    }()

    /// Local model chosen with "Use for text AI" (LocalAISetupCard).
    /// Routing is applied in `finish(saveInterview:)`, only when onboarding is committed.
    var localAISelection: LocalAIDetectionChoice?

    // Key validation state for the AI step. Kept here rather than in the step
    // view so it survives the step switching between its fit and scroll layouts.
    var keyValidation: [AIProvider: KeyValidation] = [:]

    /// "Start with sample data" on the last step (KIN-18). Opt-out: on by
    /// default so a first run shows content in every section. Rollback kill
    /// switch: flip this default to `false`.
    var seedSampleData = true

    // Validation helpers
    func draftKey(for provider: AIProvider) -> String {
        (apiKeys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A delayed provider response must not validate a replacement draft.
    func finishKeyTest(_ result: KeyValidation, for provider: AIProvider, testedKey: String) {
        guard keyValidation[provider] == .testing, draftKey(for: provider) == testedKey else { return }
        keyValidation[provider] = result
    }

    var hasAtLeastOneKey: Bool { !keyedCloudProviders.isEmpty }

    /// A cloud key or a local model is set up.
    var hasAnyAI: Bool {
        hasAtLeastOneKey || localAISelection != nil
    }

    /// Cloud providers with a typed key, in `AIProvider.cloudProviders` order.
    var keyedCloudProviders: [AIProvider] {
        AIProvider.cloudProviders.filter {
            !draftKey(for: $0).isEmpty
        }
    }

    /// Where contract analysis goes when everything else is routed locally:
    /// the first keyed cloud provider with a smart model (roadmap 7.1).
    var contractAnalysisCloudProvider: AIProvider? {
        Self.contractAnalysisOverride(keyedProviders: keyedCloudProviders)?.provider
    }

    /// Contract analysis stays on cloud when the user also saved a cloud key.
    static func contractAnalysisOverride(keyedProviders: [AIProvider]) -> CloudOverride? {
        for provider in keyedProviders where !provider.isLocal {
            if let model = provider.defaultModel(for: .smart) {
                return CloudOverride(provider: provider, modelID: model.id)
            }
        }
        return nil
    }

    // First interview (KIN-19)

    /// The warm-up interview on the last step. Created on appear by
    /// `ensureFirstInterview()`; kept while its inputs are unchanged.
    private(set) var firstInterview: FirstInterviewViewModel?
    @ObservationIgnored private(set) var firstInterviewInputs: FirstInterviewInputs?

    /// Where the AI client for the warm-up comes from. Tests replace it.
    /// `.live()` reads the router and Keychain only when a closure runs.
    @ObservationIgnored var providerSources: FirstInterviewProviderSources = .live()

    /// The database `finish` and the warm-up write to. A closure so building
    /// the view model never opens `AppDatabase.shared`; tests replace it.
    @ObservationIgnored var makeDatabase: () -> AppDatabase = { AppDatabase.shared }

    var targetRoleList: [String] {
        targetRoles
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var profileIsValid: Bool {
        !firstName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: Navigation

    func advance() {
        guard let next = OnboardingStep(rawValue: step.rawValue + 1) else { return }
        step = next
    }

    func goBack() {
        if let prev = OnboardingStep(rawValue: step.rawValue - 1) {
            step = prev
        }
    }

    // MARK: First interview

    func currentFirstInterviewInputs() -> FirstInterviewInputs {
        var providers: [FirstInterviewInputs.ProviderFingerprint] = []
        if let local = localAISelection {
            providers.append(.local(local.provider, modelID: local.modelID))
        }
        for provider in keyedCloudProviders {
            let key = draftKey(for: provider)
            providers.append(.typedKey(provider, digest: FirstInterviewInputs.digest(key)))
        }
        if providers.isEmpty { providers = [.stored] }
        let roles = targetRoleList
        return FirstInterviewInputs(
            role: roles.first ?? "",
            targetRoles: roles,
            firstName: firstName.trimmingCharacters(in: .whitespaces),
            lastName: lastName.trimmingCharacters(in: .whitespaces),
            providers: providers
        )
    }

    /// Creates the warm-up view model, or replaces it when the role, name or
    /// AI setup changed. Idempotent; never resolves a client or reads the Keychain.
    func ensureFirstInterview() {
        let inputs = currentFirstInterviewInputs()
        if firstInterview != nil, firstInterviewInputs == inputs { return }
        firstInterview?.cancel()
        firstInterview = FirstInterviewViewModel(
            role: inputs.role,
            targetRoles: inputs.targetRoles,
            firstName: inputs.firstName,
            lastName: inputs.lastName,
            database: makeDatabase(),
            resolver: { [weak self] in await self?.resolveFirstInterviewClient() }
        )
        firstInterviewInputs = inputs
    }

    /// Picks the client for the warm-up, only after the user tapped Start:
    /// (a) the onboarding local pick if reachable, (b) a key typed on the AI
    /// step (in memory, no Keychain), (c1) explicit local routing if
    /// reachable, (c2) one saved cloud key, preferring the user's smart
    /// provider. One Keychain lookup at most.
    func resolveFirstInterviewClient() async -> FirstInterviewViewModel.ResolvedClient? {
        let sources = providerSources
        func wrap(_ client: AIClientProtocol, _ modelID: String) -> FirstInterviewViewModel.ResolvedClient {
            .init(client: ThinkStrippingClient(wrapping: client, modelID: modelID), modelID: modelID)
        }
        var pinged: Set<AIProvider> = []

        // (a) Local model picked on the AI step.
        if let local = localAISelection,
           let client = FirstInterviewProviderSources.makeLocalClient(local.provider) {
            pinged.insert(local.provider)
            if await sources.isReachable(local.provider) { return wrap(client, local.modelID) }
        }

        // (b) Keys typed on the AI step.
        for provider in keyedCloudProviders {
            guard let model = provider.defaultModel(for: .smart) else { continue }
            let key = draftKey(for: provider)
            if let client = Self.makeCloudClient(provider: provider, apiKey: key) {
                return wrap(client, model.id)
            }
        }

        // (c1) Existing explicit local routing.
        for local in sources.explicitLocal() where !pinged.contains(local.provider) {
            guard let client = FirstInterviewProviderSources.makeLocalClient(local.provider) else { continue }
            pinged.insert(local.provider)
            if await sources.isReachable(local.provider) { return wrap(client, local.modelID) }
        }

        // (c2) A saved cloud key: one Keychain read for one provider.
        var ordered = sources.configuredCloud().filter { $0.supportedTiers.contains(.smart) }
        if let preferred = sources.explicitSmartProvider(), let index = ordered.firstIndex(of: preferred) {
            ordered.remove(at: index)
            ordered.insert(preferred, at: 0)
        }
        guard let provider = ordered.first, let client = sources.makeCloud(provider) else { return nil }
        return wrap(client, sources.smartModelID(provider))
    }

    /// Ends onboarding from the last step. Skip cancels the warm-up first and
    /// discards it only once `finish` succeeded, so a failed finish leaves a
    /// usable interview on screen.
    func commitFinish(_ intent: FinishIntent) async -> Bool {
        switch intent {
        case .skip:
            firstInterview?.cancel()
            guard await finish(saveInterview: false) else { return false }
            firstInterview?.discard()
            return true
        case .finish:
            return await finish(saveInterview: true)
        }
    }

    // MARK: Finish

    func finish(saveInterview: Bool) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        let database = makeDatabase()

        // 1. Profile save
        let store = ProfileStore(database: database)
        guard var profile = try? await store.fetch() else {
            ToastManager.shared.show("Profile could not be loaded. Please try again.", style: .error)
            return false
        }
        profile.firstName = firstName.trimmingCharacters(in: .whitespaces)
        profile.lastName  = lastName.trimmingCharacters(in: .whitespaces)
        profile.email     = email.trimmingCharacters(in: .whitespaces)
        profile.location  = location.trimmingCharacters(in: .whitespaces)
        profile.targetRoles = JSONStringArray(value:
            targetRoles
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        )
        do {
            try await store.save(profile)
        } catch {
            ToastManager.shared.show("Profile save failed — please try again.", style: .error)
            return false
        }

        // 2. API Keys → Keychain
        // Blank onboarding fields mean "not configured"; they must not delete
        // credentials that were already saved by an earlier installation.
        let configuredKeys = AIProvider.cloudProviders.compactMap { provider -> (AIProvider, String)? in
            let key = draftKey(for: provider)
            return key.isEmpty ? nil : (provider, key)
        }
        if !configuredKeys.isEmpty {
            let keychain = KeychainService(
                operationPrompt: "Landit is saving the API keys you entered during setup in your macOS Keychain. Landit uses each key to authenticate requests to the provider you choose."
            )
            for (provider, key) in configuredKeys {
                do {
                    try keychain.setAPIKey(key, for: provider)
                    KeychainService.setProviderConfigured(provider, configured: true)
                } catch {
                    ToastManager.shared.show("Could not save the \(provider.displayName) API key.", style: .error)
                    return false
                }
            }
        }

        // 3. Local AI → route every text feature to the chosen local model.
        if let local = localAISelection {
            var overrides: [AIFeature: CloudOverride] = [:]
            if let contract = Self.contractAnalysisOverride(keyedProviders: configuredKeys.map(\.0)) {
                overrides[.contractAnalysis] = contract
            }
            AIProviderRouter.shared.routeAllFeatures(to: local.provider, modelID: local.modelID,
                                                     cloudOverrides: overrides)
        }

        // 4. Sample data. A failure never blocks onboarding.
        let outcome = await Self.applySampleDataChoice(seedSampleData, database: database)
        if case .failed = outcome {
            ToastManager.shared.show("Sample data could not be added. You can still add your own.", style: .warning)
        }

        // 5. Warm-up interview, after the seeder so it still sees an empty
        // sessions table. Best effort: never blocks onboarding.
        if saveInterview, let interview = firstInterview {
            do {
                try await interview.save(to: SessionStore(database: database), saveInterview: true)
            } catch {
                ToastManager.shared.show("Your practice interview could not be saved.", style: .warning)
            }
        }

        apiKeys.removeAll()
        return true
    }

    enum SampleSeedOutcome {
        case skippedByUser
        case seeded
        case skippedExistingData
        case failed(Error)
    }

    /// Seeds sample data when the user left the toggle on. Never throws. On
    /// a fresh seed it clears the Dashboard banner's dismissed flag, so a
    /// re-seed shows the banner again.
    nonisolated static func applySampleDataChoice(
        _ enabled: Bool,
        database: AppDatabase,
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) async -> SampleSeedOutcome {
        guard enabled else { return .skippedByUser }
        do {
            guard try await SampleDataSeeder.seed(into: database, now: now) else {
                return .skippedExistingData
            }
            defaults.removeObject(forKey: SampleData.bannerDismissedKey)
            return .seeded
        } catch {
            return .failed(error)
        }
    }

    /// A cloud client for a key typed during onboarding (never the Keychain).
    /// Nil for local providers, which don't use keys.
    static func makeCloudClient(provider: AIProvider, apiKey: String) -> AIClientProtocol? {
        switch provider {
        case .gemini:    return GeminiClient(apiKey: apiKey)
        case .openai:    return OpenAIClient(apiKey: apiKey)
        case .anthropic: return AnthropicClient(apiKey: apiKey)
        case .groq:      return GroqClient(apiKey: apiKey)
        case .ollama, .lmStudio: return nil
        }
    }

    // MARK: Private helpers

    private func encodeJSON(_ array: [String]) -> String {
        (try? String(data: JSONEncoder().encode(array), encoding: .utf8)) ?? "[]"
    }
}
