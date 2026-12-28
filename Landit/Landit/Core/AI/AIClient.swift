import Foundation

protocol AIClientProtocol: Sendable {
    var provider: AIProvider { get }
    func complete(prompt: String, systemPrompt: String?, model: String?, timeout: TimeInterval) async throws -> String
    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String?, model: String?, type: T.Type) async throws -> T
    func stream(prompt: String, systemPrompt: String?, model: String?) -> AsyncThrowingStream<String, Error>
}

extension AIClientProtocol {
    func complete(prompt: String, systemPrompt: String? = nil, model: String? = nil, timeout: TimeInterval = 60) async throws -> String {
        try await complete(prompt: prompt, systemPrompt: systemPrompt, model: model, timeout: timeout)
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, type: T.Type) async throws -> T {
        try await completeJSON(prompt: prompt, systemPrompt: nil, model: nil, type: type)
    }
}

enum AIClientError: Error, LocalizedError {
    case noAPIKey(AIProvider)
    case invalidResponse
    case jsonParseError(String)
    case timeout
    case networkError(Error)
    case rateLimited
    case serverError(Int, String)

    var errorDescription: String? {
        switch self {
        case .noAPIKey(let provider):
            return "No API key configured for \(provider.displayName)"
        case .invalidResponse:
            return "Invalid response from AI provider"
        case .jsonParseError(let detail):
            return "Failed to parse JSON response: \(detail)"
        case .timeout:
            return "Request timed out"
        case .networkError(let error):
            return "Network error: \(error.localizedDescription)"
        case .rateLimited:
            return "Rate limited — please wait and try again"
        case .serverError(let code, let classification):
            if code == 400 && classification == "API_KEY_INVALID" {
                return "Invalid API key — check your key in Settings"
            }
            return Self.statusMessage(code)
        }
    }

    /// Providers can echo a key or submitted text in an error. Preserve only
    /// the status and the one classification needed by first-run validation.
    static func providerFailure(status: Int, body: Data) -> Self {
        if status == 400, let text = String(data: body, encoding: .utf8),
           text.contains("API_KEY_INVALID") || text.contains("API key not valid") {
            return .serverError(status, "API_KEY_INVALID")
        }
        return .serverError(status, "")
    }

    private static func statusMessage(_ code: Int) -> String {
        switch code {
        case 400: return "Bad request — the AI provider couldn't process this"
        case 401: return "Invalid API key — check your key in Settings"
        case 403: return "Access denied — your API key may lack permissions for this model"
        case 404: return "Model not found — it may have been deprecated"
        case 429: return "Rate limited — please wait and try again"
        case 500...599: return "The AI provider is having issues — try again shortly"
        default: return "Server error (\(code))"
        }
    }
}
