import Foundation

/// LM Studio client using OpenAI-compatible API at localhost:1234/v1.
/// No API key required. Delegates to OpenAIClient without an authorization header.
final class LMStudioClient: AIClientProtocol, Sendable {
    let provider: AIProvider = .lmStudio
    private let inner: OpenAIClient

    init(session: URLSession = CredentialSession.shared) {
        self.inner = OpenAIClient(
            apiKey: "",
            baseURL: "http://localhost:1234/v1",
            session: session
        )
    }

    func complete(prompt: String, systemPrompt: String? = nil, model: String? = nil, timeout: TimeInterval = 60) async throws -> String {
        try await inner.complete(
            prompt: prompt,
            systemPrompt: systemPrompt,
            model: model ?? "",
            timeout: timeout
        )
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String? = nil, model: String? = nil, type: T.Type) async throws -> T {
        try await inner.completeJSON(
            prompt: prompt,
            systemPrompt: systemPrompt,
            model: model ?? "",
            type: type
        )
    }

    func stream(prompt: String, systemPrompt: String? = nil, model: String? = nil) -> AsyncThrowingStream<String, Error> {
        inner.stream(prompt: prompt, systemPrompt: systemPrompt, model: model ?? "")
    }

    // MARK: - Discovery

    /// Health check — GET http://localhost:1234/v1/models
    static func isAvailable(session: URLSession = CredentialSession.shared) async -> Bool {
        let request = URLRequest(url: URL(string: "http://localhost:1234/v1/models")!,
                                 timeoutInterval: 3)
        return (try? await session.data(for: request)).map {
            ($0.1 as? HTTPURLResponse)?.statusCode == 200
        } ?? false
    }

    /// Fetch loaded models — GET http://localhost:1234/v1/models
    static func listModels(session: URLSession = CredentialSession.shared) async -> [String] {
        let request = URLRequest(url: URL(string: "http://localhost:1234/v1/models")!,
                                 timeoutInterval: 5)
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["data"] as? [[String: Any]] else {
            return []
        }
        return models.compactMap { $0["id"] as? String }
    }
}
