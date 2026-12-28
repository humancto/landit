import Foundation

final class OpenAIClient: AIClientProtocol, Sendable {
    let provider: AIProvider = .openai
    private let apiKey: String
    private let baseURL: String
    private let session: URLSession

    init(apiKey: String, baseURL: String = "https://api.openai.com/v1", session: URLSession = CredentialSession.shared) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.session = session
    }

    func complete(prompt: String, systemPrompt: String? = nil, model: String? = nil, timeout: TimeInterval = 60) async throws -> String {
        try await request(prompt: prompt, systemPrompt: systemPrompt, model: model, timeout: timeout, schema: nil)
    }

    func request(prompt: String, systemPrompt: String?, model: String?, timeout: TimeInterval,
                 schema: Data?) async throws -> String {
        guard let url = URL(string: "\(baseURL)/chat/completions") else {
            throw AIClientError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        var messages: [[String: String]] = []
        if let systemPrompt {
            messages.append(["role": "system", "content": systemPrompt])
        }
        messages.append(["role": "user", "content": prompt])

        var body: [String: Any] = [
            "model": model ?? "gpt-5.4-mini",
            "messages": messages,
        ]

        if let schema {
            body["temperature"] = 0
            body["response_format"] = [
                "type": "json_schema",
                "json_schema": try JSONSerialization.jsonObject(with: schema)
            ]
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
        guard let choices = json?["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIClientError.invalidResponse
        }

        return content
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String? = nil, model: String? = nil, type: T.Type) async throws -> T {
        let text = try await complete(prompt: prompt, systemPrompt: systemPrompt, model: model)
        let jsonString = text.extractJSON()
        guard let data = jsonString.data(using: .utf8) else {
            throw AIClientError.jsonParseError("Could not convert to data")
        }
        return try JSONDecoder().decode(T.self, from: data)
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
