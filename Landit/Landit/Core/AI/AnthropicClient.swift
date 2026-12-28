import Foundation

final class AnthropicClient: AIClientProtocol, Sendable {
    let provider: AIProvider = .anthropic
    private let apiKey: String
    private let session: URLSession

    init(apiKey: String, session: URLSession = CredentialSession.shared) {
        self.apiKey = apiKey
        self.session = session
    }

    func complete(prompt: String, systemPrompt: String? = nil, model: String? = nil, timeout: TimeInterval = 60) async throws -> String {
        let url = URL(string: "https://api.anthropic.com/v1/messages")!
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        var body: [String: Any] = [
            "model": model ?? "claude-sonnet-4-6",
            "max_tokens": 4096,
            "messages": [["role": "user", "content": prompt]],
        ]
        if let systemPrompt {
            body["system"] = systemPrompt
        }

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
        guard let content = json?["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else {
            throw AIClientError.invalidResponse
        }

        return text
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String? = nil, model: String? = nil, type: T.Type) async throws -> T {
        let text = try await complete(prompt: prompt, systemPrompt: systemPrompt, model: model)

        // Extract JSON from response (may be wrapped in markdown code blocks)
        let jsonString = text.extractJSON()

        guard let jsonData = jsonString.data(using: .utf8) else {
            throw AIClientError.jsonParseError("Could not convert to data")
        }

        do {
            return try JSONDecoder().decode(T.self, from: jsonData)
        } catch {
            // Retry once
            let retryText = try await complete(
                prompt: prompt + "\n\nIMPORTANT: Return ONLY valid JSON, no markdown, no explanation.",
                systemPrompt: systemPrompt,
                model: model
            )
            let retryJSON = retryText.extractJSON()
            guard let retryData = retryJSON.data(using: .utf8) else {
                throw AIClientError.jsonParseError("Retry failed")
            }
            return try JSONDecoder().decode(T.self, from: retryData)
        }
    }

    func stream(prompt: String, systemPrompt: String? = nil, model: String? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let text = try await complete(prompt: prompt, systemPrompt: systemPrompt, model: model)
                    // Simulate streaming by yielding the full response
                    continuation.yield(text)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

}
