import Foundation

/// Rules for which locally installed model ids Landit may route text features to.
///
/// One home for the rules so `LocalAIProbe`, `ModelRegistryService` and
/// `AIProviderRouter` agree on what counts as a usable on-device chat model.
/// Pure and nonisolated: safe to call from any context.
enum LocalModelFilter {

    /// Preferred families, best first. Matched against the model name only
    /// (never the tag), so `llama3.2:latest` and `llama3.2:3b` both match `llama3.2`.
    static let preferredFamilies = ["llama3.2", "qwen3", "phi4-mini", "gemma3", "llama3.1"]

    /// Tokens that may follow a family name without making it a different
    /// model (LM Studio ids such as `phi-4-mini-instruct`, `qwen3-gguf`).
    static let packagingSuffixes: Set<String> = ["instruct", "it", "chat", "gguf", "mlx"]

    /// Models below this many billion parameters are too small to follow
    /// Landit's JSON prompts reliably, so they are never picked automatically.
    static let minimumPreferredBillions = 3.0

    // MARK: - Chat capability

    /// False for embedding / reranker models and for Ollama `-cloud` models,
    /// which Ollama proxies to ollama.com (so they are not on-device).
    static func isChatCapable(_ id: String) -> Bool {
        let lower = id.lowercased()
        let base = lastPathComponent(lower)

        // Non-chat models.
        if lower.contains("embed") { return false }
        if base.hasPrefix("bge-") { return false }
        if base.hasPrefix("bge"), base.dropFirst(3).first?.isNumber == true { return false }
        if lower.contains("minilm") || lower.contains("rerank") { return false }
        if base.hasPrefix("text-embedding") { return false }

        // Cloud-proxied Ollama models (`gpt-oss:120b-cloud`, `kimi-k2:1t-cloud`).
        if let colon = lower.lastIndex(of: ":") {
            let tag = lower[lower.index(after: colon)...]
            if tag.hasSuffix("cloud") { return false }
        }
        if lower.contains("-cloud") { return false }

        return true
    }

    /// Keeps only chat-capable, on-device ids, preserving order.
    static func filterChat(_ ids: [String]) -> [String] {
        var seen: Set<String> = []
        return ids.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && isChatCapable($0) && seen.insert($0).inserted }
    }

    // MARK: - Ranking

    /// The id Landit should use by default from a list of installed models.
    ///
    /// Callers pass a list already run through `filterChat`, so the fallback can
    /// never return an embedding or cloud id. Returns the original id unchanged.
    static func best(_ ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        let parsed = ids.map { (id: $0, parts: Parts($0)) }
        let eligible = parsed.filter { !$0.parts.isExcluded }

        for family in preferredFamilies {
            if let match = eligible.first(where: { $0.parts.matches(family: family) }) {
                return match.id
            }
        }
        return eligible.first?.id ?? ids.first
    }

    // MARK: - Parsing helpers

    /// Normalized view of a model id, used for matching only.
    struct Parts {
        let nameTokens: [String]
        let tagTokens: [String]

        init(_ id: String) {
            let base = LocalModelFilter.lastPathComponent(id.lowercased())
            let name: Substring
            let tag: Substring
            if let colon = base.lastIndex(of: ":") {
                name = base[..<colon]
                tag = base[base.index(after: colon)...]
            } else {
                name = Substring(base)
                tag = ""
            }
            nameTokens = LocalModelFilter.tokens(name)
            tagTokens = LocalModelFilter.tokens(tag)
        }

        /// Too small (< 3B) or a vision variant.
        var isExcluded: Bool {
            if nameTokens.contains("vision") { return true }
            for token in nameTokens + tagTokens {
                if let size = LocalModelFilter.sizeInBillions(token),
                   size < LocalModelFilter.minimumPreferredBillions {
                    return true
                }
            }
            return false
        }

        /// `name == family`, or the name starts with the family followed by a
        /// size token or a packaging suffix (`instruct`, `gguf`, ...). Separators are ignored when comparing, so LM Studio's
        /// `llama-3.2-3b-instruct` and `phi-4-mini-instruct` match `llama3.2`
        /// and `phi4-mini`.
        func matches(family: String) -> Bool {
            let target = LocalModelFilter.compact(family)
            var prefix = ""
            for (index, token) in nameTokens.enumerated() {
                prefix += token
                guard prefix == target else {
                    if prefix.count >= target.count { return false }
                    continue
                }
                let next = index + 1
                if next == nameTokens.count { return true }
                let following = nameTokens[next]
                return LocalModelFilter.sizeInBillions(following) != nil
                    || LocalModelFilter.packagingSuffixes.contains(following)
            }
            return false
        }
    }

    /// Splits on `-`, `_` and `:` only, so `3.2` and `1.7b` stay whole.
    static func tokens(_ s: Substring) -> [String] {
        s.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == ":" }).map(String.init)
    }

    /// `compact("phi4-mini") == "phi4mini"`.
    static func compact(_ s: String) -> String {
        s.lowercased().filter { $0 != "-" && $0 != "_" }
    }

    /// Parameter count in billions when the whole token is a size token
    /// (`3b`, `1.7b`, `270m`), otherwise nil. Never a substring match, so
    /// `11b` is 11 and never "contains 1b".
    static func sizeInBillions(_ token: String) -> Double? {
        guard let unit = token.last, unit == "b" || unit == "m" else { return nil }
        // Gemma 4 uses effective-size tags such as e2b and e4b.
        let number = (unit == "b" && token.hasPrefix("e")) ? token.dropFirst().dropLast() : token.dropLast()
        guard !number.isEmpty,
              number.allSatisfy({ $0.isNumber || $0 == "." }),
              number.first?.isNumber == true,
              number.last?.isNumber == true,
              number.filter({ $0 == "." }).count <= 1,
              let value = Double(number) else { return nil }
        return unit == "m" ? value / 1000 : value
    }

    static func lastPathComponent(_ s: String) -> String {
        guard let slash = s.lastIndex(of: "/") else { return s }
        return String(s[s.index(after: slash)...])
    }
}
