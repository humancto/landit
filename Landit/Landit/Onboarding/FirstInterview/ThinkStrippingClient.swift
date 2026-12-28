import Foundation

/// Wraps the client used by the onboarding warm-up interview.
///
/// Thinking models (Qwen3, deepseek-r1 distills) put `<think>…</think>` in
/// front of the reply. That breaks `String.extractJSON()` (first `{` to last
/// `}`) in FeedbackGenerator and pollutes follow-up questions, so every reply
/// has its reasoning removed here. For Qwen3 on a local provider, `noThink`
/// also appends the `/no_think` soft switch so the model skips most of the
/// reasoning and answers within the follow-up timeout.
struct ThinkStrippingClient: AIClientProtocol, Sendable {
    let inner: AIClientProtocol
    let noThink: Bool

    init(inner: AIClientProtocol, noThink: Bool) {
        self.inner = inner
        self.noThink = noThink
    }

    /// Wraps `inner`, turning on `/no_think` only for a local Qwen3 model.
    init(wrapping inner: AIClientProtocol, modelID: String) {
        self.init(inner: inner, noThink: Self.wantsNoThink(provider: inner.provider, modelID: modelID))
    }

    var provider: AIProvider { inner.provider }

    static let noThinkSuffix = "\n/no_think"

    static func wantsNoThink(provider: AIProvider, modelID: String) -> Bool {
        provider.isLocal && modelID.lowercased().hasPrefix("qwen3")
    }

    func complete(prompt: String, systemPrompt: String?, model: String?, timeout: TimeInterval) async throws -> String {
        let finalPrompt = noThink ? prompt + Self.noThinkSuffix : prompt
        let raw = try await inner.complete(prompt: finalPrompt, systemPrompt: systemPrompt, model: model, timeout: timeout)
        return Self.stripThinking(raw)
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String?, model: String?, type: T.Type) async throws -> T {
        try await inner.completeJSON(prompt: prompt, systemPrompt: systemPrompt, model: model, type: type)
    }

    func stream(prompt: String, systemPrompt: String?, model: String?) -> AsyncThrowingStream<String, Error> {
        inner.stream(prompt: prompt, systemPrompt: systemPrompt, model: model)
    }

    /// Removes every `<think>…</think>` block (across newlines) and, when a
    /// `<think>` is never closed, everything from it to the end. Trimmed.
    static func stripThinking(_ text: String) -> String {
        var result = text.replacingOccurrences(
            of: "(?s)<think>.*?</think>",
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        if let open = result.range(of: "<think>", options: .caseInsensitive) {
            result = String(result[..<open.lowerBound])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
