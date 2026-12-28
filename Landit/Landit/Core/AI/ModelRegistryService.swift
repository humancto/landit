import Foundation
import os

/// Fetches available models from AI provider APIs and caches them locally.
/// Model listing endpoints are free (no tokens consumed).
///
/// Cloud model lists use provider-specific filters for structured output.
/// Local servers advertise chat models directly, including Gemma variants.
@MainActor
final class ModelRegistryService {
    static let shared = ModelRegistryService()

    private let defaults: UserDefaults
    private let session: URLSession
    private let logger = Logger(subsystem: "com.landit.app", category: "ModelRegistry")
    private let cacheKey = "ai.modelRegistry.v2"
    private let cacheVersion = 4

    /// In-memory cache of fetched models per provider.
    private(set) var fetchedModels: [AIProvider: [FetchedModel]] = [:]

    /// Last fetch time per provider.
    private(set) var lastFetched: [AIProvider: Date] = [:]

    /// Whether a fetch is in progress per provider.
    private(set) var isFetching: [AIProvider: Bool] = [:]

    init(defaults: UserDefaults = .standard, session: URLSession = CredentialSession.shared) {
        self.defaults = defaults
        self.session = session
        let storedVersion = defaults.integer(forKey: "\(cacheKey).version")
        if storedVersion < cacheVersion {
            defaults.removeObject(forKey: cacheKey)
            defaults.set(cacheVersion, forKey: "\(cacheKey).version")
        }
        loadCache()
    }

    // MARK: - Public

    /// Fetch models for a provider. Requires an API key for cloud providers.
    func fetchModels(for provider: AIProvider, apiKey: String) async {
        // Local providers use fetchLocalModels() instead
        if provider.isLocal {
            await fetchLocalModels(for: provider)
            return
        }
        guard !apiKey.isEmpty else { return }
        guard provider != .anthropic else { return } // No list endpoint

        isFetching[provider] = true
        defer { isFetching[provider] = false }

        do {
            let raw: [FetchedModel]
            switch provider {
            case .gemini:
                raw = try await fetchGeminiModels(apiKey: apiKey)
            case .openai:
                raw = try await fetchOpenAICompatible(apiKey: apiKey, baseURL: "https://api.openai.com/v1")
            case .groq:
                raw = try await fetchOpenAICompatible(apiKey: apiKey, baseURL: "https://api.groq.com/openai/v1")
            case .anthropic:
                return
            case .ollama, .lmStudio:
                return // handled above
            }
            fetchedModels[provider] = raw
            lastFetched[provider] = Date()
            saveCache()
            logger.info("Fetched \(raw.count) compatible models for \(provider.rawValue)")
        } catch {
            logger.error("Model lookup failed for \(provider.rawValue) (code \((error as NSError).code))")
        }
    }

    /// Fetch models from a locally running provider (Ollama or LM Studio).
    func fetchLocalModels(for provider: AIProvider) async {
        guard provider.isLocal else { return }
        isFetching[provider] = true
        defer { isFetching[provider] = false }

        // The probe also checks remote metadata. An Ollama alias can point
        // to a hosted model even without a "-cloud" suffix.
        let outcome: LocalAIEndpointOutcome
        switch provider {
        case .ollama: outcome = await LocalAIProbe.probeOllama(session: session, timeout: 5)
        case .lmStudio: outcome = await LocalAIProbe.probeLMStudio(session: session, timeout: 5)
        default: return
        }
        if case .detected(let server) = outcome {
            applyLocalModels(server.models, for: provider, reportedCount: server.reportedCount)
        }
    }

    /// Store the model ids a local provider reported, keeping only chat-capable,
    /// on-device ids (see `LocalModelFilter`).
    ///
    /// - Empty input: the provider has nothing installed (or is down); keep the
    ///   last known list.
    /// - Input that filters to nothing (only embedding or `-cloud` models):
    ///   replace the cache with `[]`, so a stale unfiltered list cannot survive.
    ///
    /// `reportedCount` is how many models the server listed before the caller
    /// dropped any (LocalAIProbe drops Ollama remote entries first); it decides
    /// between the two cases above. Defaults to `names.count`.
    func applyLocalModels(_ names: [String], for provider: AIProvider, reportedCount: Int? = nil) {
        guard provider.isLocal else { return }
        guard (reportedCount ?? names.count) > 0 else {
            logger.info("No models found for \(provider.rawValue)")
            return
        }
        let chat = LocalModelFilter.filterChat(names)
        fetchedModels[provider] = chat.map { name in
            FetchedModel(
                id: name,
                displayName: name,
                description: nil,
                inputTokenLimit: nil,
                outputTokenLimit: nil
            )
        }
        lastFetched[provider] = Date()
        saveCache()
        logger.info("Cached \(chat.count) of \(names.count) local models for \(provider.rawValue)")
    }

    /// Replace a provider's cached list verbatim (nil removes it). Used to put
    /// back a snapshot taken from `fetchedModels`, e.g. by tests that seed `.shared`.
    func restoreFetchedModels(_ models: [FetchedModel]?, for provider: AIProvider) {
        fetchedModels[provider] = models
        saveCache()
    }

    /// Chat-capable model ids fetched from a local provider. Never built-ins.
    func cachedLocalModelIDs(for provider: AIProvider) -> [String] {
        guard provider.isLocal else { return [] }
        return LocalModelFilter.filterChat((fetchedModels[provider] ?? []).map(\.id))
    }

    /// Returns models for a provider: dynamic (API-fetched) merged with hardcoded fallbacks.
    /// Only returns models verified to support JSON-structured output.
    func models(for provider: AIProvider) -> [AIModel] {
        // Local providers: return fetched models only (whatever the user has installed).
        // builtInModels are only used as fallback when server isn't reachable.
        if provider.isLocal {
            // Filter on read too, so a cache written before LocalModelFilter
            // existed never surfaces embedding or -cloud ids.
            let fetched = cachedLocalModelIDs(for: provider)
            guard !fetched.isEmpty else {
                return provider.builtInModels
            }
            return fetched.map { id in
                let tier = inferTier(modelId: id, provider: provider)
                // Keep exact tags even for caches written with truncated display names.
                return AIModel(id: id, name: id, tier: tier,
                               costHint: "Free", qualityHint: "Local model")
            }
        }

        let hardcoded = provider.builtInModels
        guard let fetched = fetchedModels[provider], !fetched.isEmpty else {
            return hardcoded
        }

        // Start with hardcoded (known-good, have cost hints etc.)
        let hardcodedIDs = Set(hardcoded.map { $0.id })
        var result = hardcoded

        // Append API-discovered models not already in the hardcoded list
        for fm in fetched where !hardcodedIDs.contains(fm.id) {
            let tier = inferTier(modelId: fm.id, provider: provider)
            result.append(AIModel(
                id: fm.id,
                name: fm.displayName,
                tier: tier,
                costHint: "~",
                qualityHint: fm.description ?? "Discovered via API"
            ))
        }

        // Remove hardcoded models that are NOT in the fetched list — they may
        // have been deprecated/removed. Keep live models (not fetched via API).
        let fetchedIDs = Set(fetched.map { $0.id })
        result = result.filter { model in
            model.tier == .live || fetchedIDs.contains(model.id) || !hardcodedIDs.contains(model.id)
        }

        return result
    }

    /// Whether we have cached models for this provider.
    func hasCachedModels(for provider: AIProvider) -> Bool {
        if provider.isLocal {
            return !cachedLocalModelIDs(for: provider).isEmpty
        }
        return !(fetchedModels[provider]?.isEmpty ?? true)
    }

    // MARK: - Gemini

    /// Gemini models endpoint: GET /v1beta/models
    /// Filter: must have `generateContent` in supportedGenerationMethods,
    /// must be `gemini-*` family (not gemma, learnlm, palm, etc.),
    /// must not be image-only, TTS, or embedding variant.
    private func fetchGeminiModels(apiKey: String) async throws -> [FetchedModel] {
        var result: [FetchedModel] = []
        var pageToken: String?

        repeat {
            var urlString = "https://generativelanguage.googleapis.com/v1beta/models?pageSize=100"
            if let token = pageToken {
                urlString += "&pageToken=\(token)"
            }
            var request = URLRequest(url: URL(string: urlString)!, timeoutInterval: 15)
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw ModelFetchError.httpError
            }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let models = json?["models"] as? [[String: Any]] ?? []

            for model in models {
                guard let name = model["name"] as? String,
                      let displayName = model["displayName"] as? String,
                      let methods = model["supportedGenerationMethods"] as? [String] else {
                    continue
                }

                // Must support text generation
                guard methods.contains("generateContent") else { continue }

                let id = name.replacingOccurrences(of: "models/", with: "")

                // ── JSON-capable model families only ──
                // Only gemini-* models support responseMimeType: "application/json".
                // Gemma, LearnLM, PaLM, text-bison etc. return plain text only.
                guard id.hasPrefix("gemini-") else { continue }

                // Skip non-text variants (image generation, TTS, embeddings)
                if Self.geminiExcludePatterns.contains(where: { id.contains($0) }) { continue }

                // Skip date-stamped snapshots — prefer stable aliases that auto-update.
                // e.g. gemini-2.5-flash-preview-04-17 → use gemini-2.5-flash instead
                if id.range(of: #"-\d{2}-\d{2}$"#, options: .regularExpression) != nil { continue }

                // Skip old/deprecated versions
                if id.hasPrefix("gemini-1.0") || id.hasPrefix("gemini-1.5") { continue }
                if id == "gemini-2.5-pro" { continue }

                let desc = model["description"] as? String
                let inputLimit = model["inputTokenLimit"] as? Int
                let outputLimit = model["outputTokenLimit"] as? Int

                result.append(FetchedModel(
                    id: id,
                    displayName: displayName,
                    description: desc,
                    inputTokenLimit: inputLimit,
                    outputTokenLimit: outputLimit
                ))
            }

            pageToken = json?["nextPageToken"] as? String
        } while pageToken != nil

        return result
    }

    private static let geminiExcludePatterns = [
        "-tts",        // text-to-speech
        "-image",      // image generation
        "embedding",   // embedding models
        "aqa",         // attributed question answering
        "bisheng",     // internal/experimental
    ]

    // MARK: - OpenAI-compatible (OpenAI + Groq)

    /// OpenAI/Groq: GET /v1/models
    /// Filter: only known chat model families that support JSON response_format.
    private func fetchOpenAICompatible(apiKey: String, baseURL: String) async throws -> [FetchedModel] {
        var request = URLRequest(url: URL(string: "\(baseURL)/models")!, timeoutInterval: 15)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ModelFetchError.httpError
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let models = json?["data"] as? [[String: Any]] ?? []

        return models.compactMap { model -> FetchedModel? in
            guard let id = model["id"] as? String else { return nil }
            let lower = id.lowercased()

            // ── JSON-capable model families only ──
            // These families support response_format: { type: "json_object" }
            let jsonCapablePrefixes = [
                // OpenAI
                "gpt-4o", "gpt-4-turbo", "gpt-5", "o1", "o3", "o4", "chatgpt-4o",
                // Groq-hosted (support JSON mode via Groq API)
                "llama-3.1-", "llama-3.3-", "llama-4-",
                "mixtral-", "qwen-",
            ]
            guard jsonCapablePrefixes.contains(where: { lower.hasPrefix($0) }) else { return nil }

            // Skip non-chat variants
            if lower.contains("audio") || lower.contains("realtime") ||
               lower.contains("search") || lower.contains("ft-") ||
               lower.contains("instruct") { return nil }

            // Skip date-stamped snapshots (e.g. gpt-4o-2024-08-06)
            if id.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { return nil }

            let displayName = Self.prettifyModelName(id)
            return FetchedModel(
                id: id,
                displayName: displayName,
                description: nil,
                inputTokenLimit: nil,
                outputTokenLimit: nil
            )
        }
    }

    /// Clean up raw model IDs into human-readable names.
    /// "gpt-5.4-mini" → "GPT 5.4 Mini", "llama-3.3-70b-versatile" → "Llama 3.3 70B Versatile"
    private static func prettifyModelName(_ id: String) -> String {
        id.replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { word in
                let s = String(word)
                // Uppercase known acronyms
                if ["gpt", "llm", "ai"].contains(s.lowercased()) { return s.uppercased() }
                // Keep version numbers as-is
                if s.first?.isNumber == true { return s }
                // Capitalize first letter
                return s.prefix(1).uppercased() + s.dropFirst()
            }
            .joined(separator: " ")
    }

    // MARK: - Tier Inference

    private func inferTier(modelId: String, provider: AIProvider) -> AITier {
        let lower = modelId.lowercased()

        // Local models are never .live: only Gemini has a real-time API, and a
        // local id that happens to contain "live" must stay visible in pickers.
        // Most small local models are fast-tier.
        if provider.isLocal {
            if lower.contains("70b") || lower.contains("32b") || lower.contains("pro") { return .smart }
            return .fast
        }

        if lower.contains("live") { return .live }

        // Fast-tier indicators
        if lower.contains("flash") || lower.contains("lite") ||
           lower.contains("mini") || lower.contains("instant") ||
           lower.contains("8b") || lower.contains("haiku") { return .fast }

        // Default to smart (Pro, full-size, reasoning models)
        return .smart
    }

    // MARK: - Cache

    private func loadCache() {
        guard let data = defaults.data(forKey: cacheKey),
              let cache = try? JSONDecoder().decode(ModelCache.self, from: data) else {
            return
        }
        for (key, value) in cache.models {
            if let provider = AIProvider(rawValue: key) {
                fetchedModels[provider] = value
            }
        }
        for (key, value) in cache.timestamps {
            if let provider = AIProvider(rawValue: key) {
                lastFetched[provider] = value
            }
        }
    }

    private func saveCache() {
        var models: [String: [FetchedModel]] = [:]
        for (provider, list) in fetchedModels {
            models[provider.rawValue] = list
        }
        var timestamps: [String: Date] = [:]
        for (provider, date) in lastFetched {
            timestamps[provider.rawValue] = date
        }
        let cache = ModelCache(models: models, timestamps: timestamps)
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: cacheKey)
        }
    }
}

// MARK: - Supporting Types

struct FetchedModel: Codable, Sendable {
    let id: String
    let displayName: String
    let description: String?
    let inputTokenLimit: Int?
    let outputTokenLimit: Int?
}

private struct ModelCache: Codable {
    let models: [String: [FetchedModel]]
    let timestamps: [String: Date]
}

private enum ModelFetchError: Error {
    case httpError
}
