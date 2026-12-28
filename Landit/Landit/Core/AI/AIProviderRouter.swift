import Foundation

// MARK: - Provider

enum AIProvider: String, CaseIterable, Codable, Sendable {
    case gemini
    case openai
    case anthropic
    case groq
    case ollama
    case lmStudio

    /// Whether this provider runs locally (no API key, localhost endpoint).
    var isLocal: Bool {
        switch self {
        case .ollama, .lmStudio: return true
        default: return false
        }
    }

    /// Cloud providers that require API keys.
    static var cloudProviders: [AIProvider] { allCases.filter { !$0.isLocal } }
    /// Local providers that run on localhost.
    static var localProviders: [AIProvider] { allCases.filter { $0.isLocal } }

    var displayName: String {
        switch self {
        case .gemini: return "Google Gemini"
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .groq: return "Groq"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        }
    }

    var symbolName: String {
        switch self {
        case .gemini: return "sparkles"
        case .openai: return "circle.hexagongrid.fill"
        case .anthropic: return "sparkle"
        case .groq: return "bolt.fill"
        case .ollama: return "desktopcomputer"
        case .lmStudio: return "cpu"
        }
    }

    /// Unicode brand character for a more recognizable logo
    var brandIcon: String {
        switch self {
        case .anthropic: return "✴" // Anthropic's starburst
        case .openai: return "◎"    // OpenAI's concentric rings
        case .gemini: return "✦"    // Gemini's four-pointed star
        case .groq: return "⚡"     // Groq's speed/lightning
        case .ollama: return "🦙"   // Ollama's llama
        case .lmStudio: return "🧪" // LM Studio's lab
        }
    }

    var brandColor: String {
        switch self {
        case .gemini: return "gemini"       // blue
        case .openai: return "openai"       // green-ish
        case .anthropic: return "anthropic" // orange/coral
        case .groq: return "groq"           // purple
        case .ollama: return "ollama"       // purple-ish
        case .lmStudio: return "lmstudio"   // cyan
        }
    }

    var keyPrefix: String {
        switch self {
        case .gemini: return "AI"
        case .openai: return "sk-"
        case .anthropic: return "sk-ant-"
        case .groq: return "gsk_"
        case .ollama, .lmStudio: return ""
        }
    }

    var supportsLiveVoice: Bool {
        self == .gemini
    }

    var supportsVision: Bool {
        switch self {
        case .gemini, .openai, .anthropic: return true
        case .groq, .ollama, .lmStudio: return false
        }
    }

    /// Dynamic models: merges hardcoded defaults with any models fetched from the API.
    /// Call `ModelRegistryService.shared.fetchModels(for:apiKey:)` to refresh.
    @MainActor
    var models: [AIModel] {
        ModelRegistryService.shared.models(for: self)
    }

    /// Built-in hardcoded model list. Used as fallback when no API fetch has been done.
    ///
    /// Model IDs verified against official docs on 2026-04-09:
    /// - Anthropic: platform.claude.com/docs/en/docs/about-claude/models
    /// - Gemini:    ai.google.dev/gemini-api/docs/models
    /// - OpenAI:    developers.openai.com/api/docs/models/all
    /// - Groq:      console.groq.com/docs/models
    /// Use stable aliases (not date-stamped snapshots) so we ride forward
    /// automatically when the provider rotates the underlying snapshot.
    var builtInModels: [AIModel] {
        switch self {
        case .anthropic: return [
            AIModel(id: "claude-haiku-4-5",  name: "Claude Haiku 4.5",
                    tier: .fast, costHint: "$1/$5",   qualityHint: "Near-frontier, fastest"),
            AIModel(id: "claude-sonnet-4-6", name: "Claude Sonnet 4.6",
                    tier: .smart, costHint: "$3/$15", qualityHint: "Best speed + intelligence"),
            AIModel(id: "claude-opus-4-6",   name: "Claude Opus 4.6",
                    tier: .smart, costHint: "$5/$25", qualityHint: "Most intelligent for coding"),
        ]
        case .gemini: return [
            AIModel(id: "gemini-2.5-flash",  name: "Gemini 2.5 Flash",
                    tier: .fast, costHint: "$",  qualityHint: "Low-latency reasoning"),
            AIModel(id: "gemini-3.1-flash-lite-preview", name: "Gemini 3.1 Flash Lite",
                    tier: .fast, costHint: "$",  qualityHint: "Cheapest, high-volume"),
            AIModel(id: "gemini-3.1-pro-preview", name: "Gemini 3.1 Pro",
                    tier: .smart, costHint: "$$$", qualityHint: "Latest, best reasoning"),
            // Gemini Live API — model is locked here because the wire format
            // (realtimeInput.audio, websocket text frames) is incompatible
            // with other Gemini models. See CLAUDE.md "Gemini Live API" notes.
            AIModel(id: "gemini-3.1-flash-live-preview", name: "Gemini 3.1 Live",
                    tier: .live, costHint: "$$", qualityHint: "Real-time voice/video"),
        ]
        case .openai: return [
            AIModel(id: "gpt-5.4-mini",      name: "GPT-5.4 mini",
                    tier: .fast, costHint: "$",  qualityHint: "Cheap & fast"),
            AIModel(id: "gpt-5.4",           name: "GPT-5.4",
                    tier: .smart, costHint: "$$", qualityHint: "Best at scale"),
            AIModel(id: "o3",                name: "o3",
                    tier: .smart, costHint: "$$$", qualityHint: "Deepest reasoning"),
        ]
        case .groq: return [
            AIModel(id: "llama-3.1-8b-instant",    name: "Llama 3.1 8B Instant",
                    tier: .fast, costHint: "Free", qualityHint: "Ultra fast"),
            AIModel(id: "llama-3.3-70b-versatile", name: "Llama 3.3 70B",
                    tier: .smart, costHint: "Free", qualityHint: "Strong & free"),
            AIModel(id: "openai/gpt-oss-120b",     name: "GPT-OSS 120B",
                    tier: .smart, costHint: "Free", qualityHint: "Largest open model"),
        ]
        case .ollama: return [
            AIModel(id: "qwen3:4b",     name: "Qwen3 4B",
                    tier: .fast, costHint: "Free", qualityHint: "Best small model, tool-calling"),
            AIModel(id: "phi4-mini",     name: "Phi-4 Mini",
                    tier: .fast, costHint: "Free", qualityHint: "Microsoft, structured output"),
            AIModel(id: "gemma3:4b",     name: "Gemma 3 4B",
                    tier: .fast, costHint: "Free", qualityHint: "Google, multilingual"),
            AIModel(id: "llama3.2:3b",   name: "Llama 3.2 3B",
                    tier: .smart, costHint: "Free", qualityHint: "Meta, general purpose"),
        ]
        case .lmStudio: return [
            AIModel(id: "qwen3-4b",      name: "Qwen3 4B",
                    tier: .fast, costHint: "Free", qualityHint: "Best small model"),
            AIModel(id: "llama-3.2-3b",  name: "Llama 3.2 3B",
                    tier: .smart, costHint: "Free", qualityHint: "Meta, general purpose"),
        ]
        }
    }

    /// Which tiers this provider can serve. Live is Gemini-only.
    /// Uses builtInModels (not dynamic) so this is safe from any context.
    var supportedTiers: Set<AITier> {
        Set(builtInModels.map { $0.tier })
    }

    func defaultModel(for tier: AITier) -> AIModel? {
        builtInModels.first { $0.tier == tier }
    }
}

// MARK: - Model & Tier

struct AIModel: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let tier: AITier
    let costHint: String     // "$", "$$", "$$$", "Free"
    let qualityHint: String  // short human description
}

/// Three task classes. Each feature maps to exactly one tier. Users pick
/// which provider (and model within that provider) serves each tier —
/// not per-feature, to keep the setup surface small.
enum AITier: String, CaseIterable, Sendable {
    case fast   // bulk, latency-sensitive: scoring, form parsing, quick analysis
    case smart  // reasoning-heavy: cover letters, contract review, resume, coaching
    case live   // real-time audio/video (Gemini only, locked)

    var displayName: String {
        switch self {
        case .fast: return "Fast"
        case .smart: return "Smart"
        case .live: return "Live"
        }
    }

    var description: String {
        switch self {
        case .fast: return "Bulk scoring, quick analysis"
        case .smart: return "Cover letters, contracts, coaching"
        case .live: return "Real-time voice interviews"
        }
    }

    var symbolName: String {
        switch self {
        case .fast: return "bolt.fill"
        case .smart: return "brain.head.profile"
        case .live: return "waveform"
        }
    }
}

// MARK: - Feature → Tier mapping

enum AIFeature: String, CaseIterable, Sendable {
    case scoring
    case coverLetter = "cover_letter"
    case resumeTailoring = "resume_tailoring"
    case formAnalysis = "form_analysis"
    case interviewer
    case coach
    case analyzer
    case profileAnalysis = "profile_analysis"
    case resumeAnalysis = "resume_analysis"
    case coverLetterScoring = "cover_letter_scoring"
    case contractAnalysis = "contract_analysis"
    case offerAnalysis = "offer_analysis"

    var displayName: String {
        switch self {
        case .scoring: return "Job Scoring"
        case .coverLetter: return "Cover Letters"
        case .resumeTailoring: return "Resume Tailoring"
        case .formAnalysis: return "Form Analysis"
        case .interviewer: return "Live Interviews"
        case .coach: return "Career Coach"
        case .analyzer: return "Interview Feedback"
        case .profileAnalysis: return "LinkedIn Analysis"
        case .resumeAnalysis: return "Resume Review"
        case .coverLetterScoring: return "Cover Letter Review"
        case .contractAnalysis: return "Contract Review"
        case .offerAnalysis: return "Offer Comparison"
        }
    }

    /// Every feature maps to exactly one tier. This is the single source
    /// of truth for routing; it replaces the old per-feature provider map.
    var tier: AITier {
        switch self {
        case .scoring, .formAnalysis, .profileAnalysis:
            return .fast
        case .coverLetter, .resumeTailoring, .resumeAnalysis,
             .coverLetterScoring, .contractAnalysis, .offerAnalysis, .coach, .analyzer:
            return .smart
        case .interviewer:
            return .live
        }
    }
}

// MARK: - Router

/// A feature pinned to a cloud provider by `AIProviderRouter.routeAllFeatures`.
struct CloudOverride: Sendable, Equatable {
    let provider: AIProvider
    let modelID: String
}

/// Single source of truth for "which provider + which model runs a given
/// feature right now." Users configure one (provider, model) pair per tier
/// in Settings; every feature inherits from its tier.
///
/// Live tier is locked: Gemini is the only provider that has a real-time
/// audio/video API, and the model is pinned to `gemini-3.1-flash-live-preview`
/// because the wire format of other Gemini models is incompatible.
@MainActor
@Observable
final class AIProviderRouter {
    static let shared = AIProviderRouter()

    private let keychain: KeychainServiceProtocol
    private let defaults: UserDefaults

    /// (tier → provider) — which provider owns this tier for the user.
    /// Live is always .gemini and not user-configurable.
    private var tierProvider: [AITier: AIProvider] = [:]

    /// ((provider, tier) → modelID) — which model this provider uses when
    /// serving that tier. Stored as a flat dict keyed by "<provider>:<tier>".
    private var providerTierModel: [String: String] = [:]

    /// Per-feature provider overrides. When a user picks a specific provider
    /// for a feature (e.g., Resume Analysis → Gemini), it's stored here and
    /// takes precedence over the tier-level default.
    private(set) var featureProvider: [AIFeature: AIProvider] = [:]

    /// Per-feature model overrides. Allows a feature to use a model from any
    /// tier (e.g., resume analysis using gemini-2.5-flash instead of pro).
    private(set) var featureModel: [AIFeature: String] = [:]

    private let tierProviderKey = "ai.router.tierProvider.v1"
    private let providerTierModelKey = "ai.router.providerTierModel.v1"
    private let featureProviderKey = "ai.router.featureProvider.v1"
    private let featureModelKey = "ai.router.featureModel.v1"

    init(keychain: KeychainServiceProtocol = KeychainService(),
         defaults: UserDefaults = .standard) {
        self.keychain = keychain
        self.defaults = defaults
        load()
    }

    // MARK: Persistence

    private func load() {
        // Tier → provider
        if let raw = defaults.dictionary(forKey: tierProviderKey) as? [String: String] {
            for (k, v) in raw {
                if let tier = AITier(rawValue: k), let provider = AIProvider(rawValue: v) {
                    tierProvider[tier] = provider
                }
            }
        }
        // Provider+tier → model
        if let raw = defaults.dictionary(forKey: providerTierModelKey) as? [String: String] {
            providerTierModel = raw
        }
        // Feature → provider overrides
        if let raw = defaults.dictionary(forKey: featureProviderKey) as? [String: String] {
            for (k, v) in raw {
                if let feature = AIFeature(rawValue: k), let provider = AIProvider(rawValue: v) {
                    featureProvider[feature] = provider
                }
            }
        }
        // Feature → model overrides
        if let raw = defaults.dictionary(forKey: featureModelKey) as? [String: String] {
            for (k, v) in raw {
                if let feature = AIFeature(rawValue: k) {
                    featureModel[feature] = v
                }
            }
        }
        // Live tier is always Gemini, locked
        tierProvider[.live] = .gemini
    }

    private func save() {
        var tierDict: [String: String] = [:]
        for (tier, provider) in tierProvider where tier != .live {
            tierDict[tier.rawValue] = provider.rawValue
        }
        defaults.set(tierDict, forKey: tierProviderKey)
        defaults.set(providerTierModel, forKey: providerTierModelKey)
        var featureDict: [String: String] = [:]
        for (feature, provider) in featureProvider {
            featureDict[feature.rawValue] = provider.rawValue
        }
        defaults.set(featureDict, forKey: featureProviderKey)
        var featureModelDict: [String: String] = [:]
        for (feature, modelId) in featureModel {
            featureModelDict[feature.rawValue] = modelId
        }
        defaults.set(featureModelDict, forKey: featureModelKey)
    }

    private func modelKey(_ provider: AIProvider, _ tier: AITier) -> String {
        "\(provider.rawValue):\(tier.rawValue)"
    }

    // MARK: Queries

    /// Which provider is configured to serve this tier?
    ///
    /// Returns the user's explicit choice if they made one — EVEN IF that
    /// provider has no API key yet. Missing keys are a UI concern (red dot),
    /// not a router concern. If we silently fell back to a different provider
    /// here, the Settings picker would "snap back" every time the user picked
    /// something before entering the key, which looks like a broken picker.
    ///
    /// Only falls back when there is no explicit choice at all.
    func provider(for tier: AITier) -> AIProvider {
        if tier == .live { return .gemini }
        if let explicit = tierProvider[tier],
           explicit.supportedTiers.contains(tier) {
            return explicit
        }
        // No explicit choice — prefer a configured cloud provider that supports this tier.
        for provider in AIProvider.cloudProviders {
            let hasKey = (try? keychain.getAPIKey(for: provider)) != nil
            if hasKey && provider.supportedTiers.contains(tier) {
                return provider
            }
        }
        // Try local providers as fallback
        for provider in AIProvider.localProviders where provider.supportedTiers.contains(tier) {
            return provider
        }
        // Nothing configured — prefer Gemini (free tier available)
        return .gemini
    }

    /// The user's explicit provider for `tier`, if any. Never reads the Keychain.
    func explicitProvider(for tier: AITier) -> AIProvider? {
        guard let p = tierProvider[tier], p.supportedTiers.contains(tier) else { return nil }
        return p
    }

    /// The model this provider uses for this tier (user choice or default).
    func model(provider: AIProvider, tier: AITier) -> AIModel {
        if provider.isLocal {
            return localModel(provider: provider, tier: tier)
        }
        if let id = providerTierModel[modelKey(provider, tier)],
           let model = provider.models.first(where: { $0.id == id && $0.tier == tier }) {
            return model
        }
        return provider.defaultModel(for: tier) ?? provider.models[0]
    }

    /// Model lookup for Ollama / LM Studio.
    ///
    /// Local tiers are a heuristic (size in the name), so the stored id is
    /// accepted for any tier as long as it is installed. Order:
    /// 1. the first installed of: `preferred` (a feature's own pick), the
    ///    stored id for this tier, the stored id for the other text tier;
    /// 2. the best installed chat model (`LocalModelFilter.best`), never an
    ///    embedding model or a tiny model just because it sorts first;
    /// 3. the stored id even though the cache is empty (server down, cache
    ///    lost), so routing stays local and fails visibly instead of silently
    ///    switching to a model the user never installed;
    /// 4. the built-in default.
    private func localModel(provider: AIProvider, tier: AITier, preferred: String? = nil) -> AIModel {
        let installed = ModelRegistryService.shared.cachedLocalModelIDs(for: provider)
        let otherTier: AITier = tier == .fast ? .smart : .fast
        let candidates = [preferred,
                          providerTierModel[modelKey(provider, tier)],
                          providerTierModel[modelKey(provider, otherTier)]].compactMap { $0 }

        if let id = candidates.first(where: installed.contains),
           let model = provider.models.first(where: { $0.id == id }) {
            return model
        }
        if let id = LocalModelFilter.best(installed),
           let model = provider.models.first(where: { $0.id == id }) {
            return model
        }
        if let id = candidates.first {
            return AIModel(id: id, name: id, tier: tier, costHint: "Free", qualityHint: "Local model")
        }
        return provider.defaultModel(for: tier) ?? provider.builtInModels[0]
    }

    /// True when the user explicitly routed a tier or feature to this local
    /// provider. Such routing is honored even while the model cache is empty
    /// (Ollama not started yet), instead of falling through to a cloud key.
    func hasExplicitLocalRouting(_ provider: AIProvider) -> Bool {
        provider.isLocal && (featureProvider.values.contains(provider) || tierProvider.values.contains(provider))
    }

    /// Resolve a feature to a concrete (provider, model) pair.
    /// Checks feature-level override first, then tier default, then any configured provider.
    /// Never returns a provider without a key if a configured alternative exists.
    func resolve(feature: AIFeature) -> (provider: AIProvider, model: AIModel) {
        let tier = feature.tier

        // 1. Feature-level override with specific model (if it has a key or is local with models)
        // Local routing is checked first so a local choice never reads the Keychain.
        if let overrideProvider = featureProvider[feature],
           hasExplicitLocalRouting(overrideProvider)
            || isConfigured(overrideProvider)
            || (try? keychain.getAPIKey(for: overrideProvider)) != nil {
            if overrideProvider.isLocal, let modelId = featureModel[feature] {
                // An uninstalled pick falls back to the best installed model.
                return (overrideProvider, localModel(provider: overrideProvider, tier: tier, preferred: modelId))
            }
            if let modelId = featureModel[feature],
               let model = overrideProvider.models.first(where: { $0.id == modelId }) {
                return (overrideProvider, model)
            }
            // Provider override but no model override — use tier default for that provider
            if overrideProvider.supportedTiers.contains(tier) {
                let model = self.model(provider: overrideProvider, tier: tier)
                return (overrideProvider, model)
            }
        }

        // 2. Tier-level explicit choice (if it has a key or is local with models)
        if let explicit = tierProvider[tier],
           explicit.supportedTiers.contains(tier),
           hasExplicitLocalRouting(explicit)
            || isConfigured(explicit)
            || (try? keychain.getAPIKey(for: explicit)) != nil {
            let model = self.model(provider: explicit, tier: tier)
            return (explicit, model)
        }

        // 3. Local-first: prefer on-device models (free, private, no latency)
        for provider in AIProvider.localProviders
            where provider.supportedTiers.contains(tier)
                && ModelRegistryService.shared.hasCachedModels(for: provider) {
            let model = self.model(provider: provider, tier: tier)
            return (provider, model)
        }

        // 3b. Fall back to cloud providers if no local model available
        for provider in AIProvider.cloudProviders {
            let hasKey = (try? keychain.getAPIKey(for: provider)) != nil
            if hasKey && provider.supportedTiers.contains(tier) {
                let model = self.model(provider: provider, tier: tier)
                return (provider, model)
            }
        }

        // 4. Nothing configured — return the tier default (UI will show "no key" warning)
        let fallback = self.provider(for: tier)
        let model = self.model(provider: fallback, tier: tier)
        return (fallback, model)
    }

    /// Which features currently route through this provider?
    func features(routedTo provider: AIProvider) -> [AIFeature] {
        AIFeature.allCases.filter { self.provider(for: $0.tier) == provider }
    }

    // MARK: Mutations

    /// Assign a provider to a tier. No-op for .live (locked to Gemini).
    ///
    /// Also seeds the (provider, tier) → model map with the provider's default
    /// model for this tier if it's not already set, so the model picker in
    /// Settings has a valid selection to display immediately after a provider
    /// switch. Without this, the model picker can render with a stale ID from
    /// the previous provider and appear blank.
    func setProvider(_ provider: AIProvider, for tier: AITier) {
        guard tier != .live else { return }
        guard provider.supportedTiers.contains(tier) else { return }
        tierProvider[tier] = provider
        if providerTierModel[modelKey(provider, tier)] == nil,
           let defaultModel = provider.defaultModel(for: tier) {
            providerTierModel[modelKey(provider, tier)] = defaultModel.id
        }
        save()
    }

    /// Override the provider and model for a specific feature.
    /// Pass nil to clear the override and fall back to tier default.
    func setProvider(_ provider: AIProvider?, for feature: AIFeature) {
        if let provider {
            featureProvider[feature] = provider
        } else {
            featureProvider.removeValue(forKey: feature)
            featureModel.removeValue(forKey: feature)
        }
        save()
    }

    /// Override the model for a specific feature.
    func setModel(_ model: AIModel, for feature: AIFeature, provider: AIProvider) {
        featureProvider[feature] = provider
        featureModel[feature] = model.id
        save()
    }

    /// Choose which model a provider uses when serving a given tier.
    func setModel(_ model: AIModel, for provider: AIProvider, tier: AITier) {
        guard tier != .live else { return }
        guard model.tier == tier else { return }
        guard provider.models.contains(where: { $0.id == model.id }) else { return }
        providerTierModel[modelKey(provider, tier)] = model.id
        save()
    }

    /// Route every text feature (everything except the Live tier) to one
    /// local model. Used by onboarding and Settings.
    ///
    /// `cloudOverrides` pins individual features to a cloud provider instead
    /// (contract analysis goes to the user's keyed cloud provider, roadmap 7.1).
    /// Every text feature gets an explicit pin: a nil entry would fall to the
    /// tier provider, which this call sets to the local provider.
    func routeAllFeatures(to provider: AIProvider, modelID: String,
                          cloudOverrides: [AIFeature: CloudOverride] = [:]) {
        guard provider.isLocal else {
            assertionFailure("routeAllFeatures(to:) only routes to a local provider")
            return
        }
        tierProvider[.fast] = provider
        tierProvider[.smart] = provider
        // Load-bearing: "Use Default" in a feature's model picker clears the
        // feature pin and falls back to the tier provider + these ids, so they
        // must name the chosen model for both text tiers.
        providerTierModel[modelKey(provider, .fast)] = modelID
        providerTierModel[modelKey(provider, .smart)] = modelID

        for feature in AIFeature.allCases where feature.tier != .live {
            if let override = cloudOverrides[feature], !override.provider.isLocal {
                featureProvider[feature] = override.provider
                featureModel[feature] = override.modelID
            } else {
                featureProvider[feature] = provider
                featureModel[feature] = modelID
            }
        }
        save()
    }

    /// Read saved choices without probing the Keychain or mistaking an automatic
    /// fallback for an explicit selection. A per-feature exception means mixed use.
    var localTextChoice: LocalAIDetectionChoice? {
        guard let provider = tierProvider[.fast], provider.isLocal,
              tierProvider[.smart] == provider,
              let id = providerTierModel[modelKey(provider, .fast)],
              providerTierModel[modelKey(provider, .smart)] == id else { return nil }
        for feature in AIFeature.allCases where feature.tier != .live {
            if let pin = featureProvider[feature],
               pin != provider || featureModel[feature] != id { return nil }
        }
        return LocalAIDetectionChoice(provider: provider, modelID: id)
    }

    /// Undo local routing: drop every tier and feature assignment that points
    /// at a local provider. Cloud pins and stored model ids stay. Afterwards
    /// resolve() behaves as before onboarding: a running local model if one is
    /// cached, otherwise a cloud provider with a saved key.
    func clearLocalRouting() {
        for (tier, provider) in tierProvider where provider.isLocal && tier != .live {
            tierProvider.removeValue(forKey: tier)
        }
        for (feature, provider) in featureProvider where provider.isLocal {
            featureProvider.removeValue(forKey: feature)
            featureModel.removeValue(forKey: feature)
        }
        save()
    }

    /// Whether any tier or feature is explicitly routed to a local provider.
    var hasAnyLocalRouting: Bool {
        tierProvider.values.contains(where: \.isLocal) || featureProvider.values.contains(where: \.isLocal)
    }

    // MARK: Keys

    func isConfigured(_ provider: AIProvider) -> Bool {
        if provider.isLocal {
            return ModelRegistryService.shared.hasCachedModels(for: provider)
        }
        return (try? keychain.getAPIKey(for: provider)) != nil
    }

    func apiKey(for provider: AIProvider) -> String? {
        try? keychain.getAPIKey(for: provider)
    }

    func configuredProviders() -> [AIProvider] {
        // Provider discovery is used by pickers and status UI. Use the
        // explicit metadata written when the user saves a key instead of
        // probing the Keychain during view construction.
        var result = KeychainService.configuredProviders()
        // Only include local providers that have actually been detected (fetched models)
        let registry = ModelRegistryService.shared
        result.append(contentsOf: AIProvider.localProviders.filter {
            registry.hasCachedModels(for: $0)
        })
        return result
    }

    /// Providers that have a key AND support the given feature's tier.
    func availableProviders(for feature: AIFeature) -> [AIProvider] {
        let tier = feature.tier
        return configuredProviders().filter { $0.supportedTiers.contains(tier) }
    }
}

// MARK: - Client Factory

/// Centralized construction of AI clients from a provider. Every call site
/// that used to duplicate a `switch AIProvider` block now funnels through
/// this factory. Live-voice clients are NOT built here (GeminiLiveClient
/// has a very different lifecycle) — see LiveInterviewViewModel.
enum AIClientFactory {
    /// Build a text/JSON client for the given provider.
    /// Local providers need no key. Cloud providers return nil if no key is configured.
    @MainActor
    static func make(_ provider: AIProvider,
                     keychain: KeychainServiceProtocol = KeychainService()) -> AIClientProtocol? {
        if provider.isLocal {
            switch provider {
            case .ollama:   return OllamaClient()
            case .lmStudio: return LMStudioClient()
            default:        return nil
            }
        }
        guard let key = try? keychain.getAPIKey(for: provider) else { return nil }
        switch provider {
        case .gemini:    return GeminiClient(apiKey: key)
        case .openai:    return OpenAIClient(apiKey: key)
        case .anthropic: return AnthropicClient(apiKey: key)
        case .groq:      return GroqClient(apiKey: key)
        case .ollama, .lmStudio: return nil // handled above
        }
    }

    /// Resolve a feature → (client, modelID). Returns nil if the chosen
    /// provider has no key configured.
    @MainActor
    static func client(for feature: AIFeature,
                       router: AIProviderRouter = .shared,
                       keychain: KeychainServiceProtocol = KeychainService())
        -> (client: AIClientProtocol, modelID: String)?
    {
        let resolved = router.resolve(feature: feature)
        if let client = make(resolved.provider, keychain: keychain) {
            return (client, resolved.model.id)
        }
        // Primary provider had no key — try any provider that supports this tier.
        let tier = feature.tier
        for provider in AIProvider.allCases where provider != resolved.provider
            && provider.supportedTiers.contains(tier) {
            if let client = make(provider, keychain: keychain),
               let model = provider.defaultModel(for: tier) {
                return (client, model.id)
            }
        }
        return nil
    }
}
