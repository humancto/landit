import Foundation

/// Groq uses OpenAI-compatible API, so it delegates to OpenAIClient with a different base URL
final class GroqClient: AIClientProtocol, Sendable {
    let provider: AIProvider = .groq
    private let inner: OpenAIClient

    init(apiKey: String, session: URLSession = CredentialSession.shared) {
        self.inner = OpenAIClient(
            apiKey: apiKey,
            baseURL: "https://api.groq.com/openai/v1",
            session: session
        )
    }

    func complete(prompt: String, systemPrompt: String? = nil, model: String? = nil, timeout: TimeInterval = 60) async throws -> String {
        try await inner.complete(
            prompt: prompt,
            systemPrompt: systemPrompt,
            model: model ?? "llama-3.1-8b-instant",
            timeout: timeout
        )
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String? = nil, model: String? = nil, type: T.Type) async throws -> T {
        try await inner.completeJSON(
            prompt: prompt,
            systemPrompt: systemPrompt,
            model: model ?? "llama-3.1-8b-instant",
            type: type
        )
    }

    func stream(prompt: String, systemPrompt: String? = nil, model: String? = nil) -> AsyncThrowingStream<String, Error> {
        inner.stream(prompt: prompt, systemPrompt: systemPrompt, model: model ?? "llama-3.1-8b-instant")
    }
}
