import Foundation

final class GeminiClient: AIClientProtocol, Sendable {
    let provider: AIProvider = .gemini
    private let apiKey: String
    private let session: URLSession

    init(apiKey: String, session: URLSession = CredentialSession.shared) {
        self.apiKey = apiKey
        self.session = session
    }

    func complete(prompt: String, systemPrompt: String? = nil, model: String? = nil, timeout: TimeInterval = 60) async throws -> String {
        let modelId = model ?? "gemini-2.5-flash"
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(modelId):generateContent")!
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        var contents: [[String: Any]] = []
        if let systemPrompt {
            contents.append(["role": "user", "parts": [["text": systemPrompt]]])
            contents.append(["role": "model", "parts": [["text": "Understood. I'll follow these instructions."]]])
        }
        contents.append(["role": "user", "parts": [["text": prompt]]])

        let body: [String: Any] = ["contents": contents]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIClientError.invalidResponse
        }
        if httpResponse.statusCode == 429 { throw AIClientError.rateLimited }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AIClientError.providerFailure(status: httpResponse.statusCode, body: data)
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let candidates = json?["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw AIClientError.invalidResponse
        }

        return text
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String? = nil, model: String? = nil, type: T.Type) async throws -> T {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model ?? "gemini-2.5-flash"):generateContent")!
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        var contents: [[String: Any]] = []
        if let systemPrompt {
            contents.append(["role": "user", "parts": [["text": systemPrompt]]])
            contents.append(["role": "model", "parts": [["text": "Understood."]]])
        }
        contents.append(["role": "user", "parts": [["text": prompt]]])

        let body: [String: Any] = [
            "contents": contents,
            "generationConfig": ["responseMimeType": "application/json"],
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIClientError.invalidResponse
        }
        if httpResponse.statusCode == 429 { throw AIClientError.rateLimited }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AIClientError.providerFailure(status: httpResponse.statusCode, body: data)
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let candidates = json?["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String,
              let jsonData = text.data(using: .utf8) else {
            throw AIClientError.invalidResponse
        }

        return try JSONDecoder().decode(T.self, from: jsonData)
    }

    func stream(prompt: String, systemPrompt: String? = nil, model: String? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let text = try await complete(prompt: prompt, systemPrompt: systemPrompt, model: model)
                    continuation.yield(text)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}
