import Foundation
import os

/// Production-grade HTTP client for all job-source APIs.
///
/// Every discovery source funnels through here, so this is the single place
/// to enforce:
///
/// - Reasonable timeouts (30s default, overridable per request)
/// - Strict 2xx validation
/// - 429 / Retry-After-aware exponential backoff
/// - Retry on transient failures (5xx, timeouts, network drops)
/// - Rich error types so the pipeline can present actionable failure details
actor NetworkManager {
    static let shared = NetworkManager()

    private let session: URLSession
    private let credentialSession: URLSession
    private let logger = Logger(subsystem: "com.landit.app", category: "Network")

    /// Default retry policy — 3 total attempts with jittered exponential backoff.
    /// Callers can override per-request.
    struct RetryPolicy: Sendable {
        var maxAttempts: Int
        var initialBackoffSeconds: Double
        var maxBackoffSeconds: Double
        var retryOn5xx: Bool
        var retryOnTimeout: Bool
        var retryOn429: Bool

        static let `default` = RetryPolicy(
            maxAttempts: 3,
            initialBackoffSeconds: 1.0,
            maxBackoffSeconds: 10.0,
            retryOn5xx: true,
            retryOnTimeout: true,
            retryOn429: true
        )

        static let aggressive = RetryPolicy(
            maxAttempts: 4,
            initialBackoffSeconds: 2.0,
            maxBackoffSeconds: 15.0,
            retryOn5xx: true,
            retryOnTimeout: true,
            retryOn429: true
        )

        static let none = RetryPolicy(
            maxAttempts: 1,
            initialBackoffSeconds: 0,
            maxBackoffSeconds: 0,
            retryOn5xx: false,
            retryOnTimeout: false,
            retryOn429: false
        )
    }

    init(session: URLSession? = nil) {
        credentialSession = session ?? CredentialSession.shared
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 60
            config.waitsForConnectivity = false
            config.httpAdditionalHeaders = [
                "User-Agent": "Landit/1.0 (macOS)",
                "Accept": "application/json, text/html;q=0.9, */*;q=0.5",
            ]
            self.session = URLSession(configuration: config)
        }
    }

    // MARK: - Typed helpers (backwards-compat with existing sources)

    func get<T: Decodable>(_ url: URL, type: T.Type, policy: RetryPolicy = .default) async throws -> T {
        let data = try await getData(url, policy: policy)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingError(error)
        }
    }

    func getJSON(_ url: URL, policy: RetryPolicy = .default) async throws -> Any {
        let data = try await getData(url, policy: policy)
        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw NetworkError.decodingError(error)
        }
    }

    func getData(_ url: URL, policy: RetryPolicy = .default) async throws -> Data {
        let request = URLRequest(url: url)
        return try await executeWithRetry(request: request, policy: policy)
    }

    /// Some job APIs require credentials in the query string. Never cache
    /// these URLs or retain them in an error returned to the discovery UI.
    func getCredentialedData(_ url: URL, policy: RetryPolicy = .default) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Landit/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await executeWithRetry(request: request, policy: policy, credentialed: true)
    }

    func post<T: Decodable>(_ url: URL, body: some Encodable, type: T.Type, policy: RetryPolicy = .default) async throws -> T {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw NetworkError.encodingError(error)
        }
        let data = try await executeWithRetry(request: request, policy: policy)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingError(error)
        }
    }

    /// Sends an already-encoded JSON request body and returns the validated
    /// response bytes. This keeps callers on the same retry/status/error path
    /// as GET and typed POST requests while still supporting APIs whose payload
    /// is naturally represented as a heterogeneous JSON object.
    func postData(_ url: URL, body: Data, policy: RetryPolicy = .default) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = body
        return try await executeWithRetry(request: request, policy: policy)
    }

    // MARK: - Core retry loop

    private func executeWithRetry(
        request: URLRequest, policy: RetryPolicy, credentialed: Bool = false
    ) async throws -> Data {
        let transport = credentialed ? credentialSession : session
        var lastError: Error = NetworkError.invalidResponse
        let host = request.url?.host ?? "unknown"

        for attempt in 1...max(1, policy.maxAttempts) {
            do {
                let (data, response) = try await transport.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw NetworkError.invalidResponse
                }

                // 2xx — success
                if (200..<300).contains(http.statusCode) {
                    return data
                }

                // 429 — respect Retry-After if present, then back off
                if http.statusCode == 429, policy.retryOn429, attempt < policy.maxAttempts {
                    let retryAfter = parseRetryAfter(http) ?? backoffDelay(attempt: attempt, policy: policy)
                    logger.warning("[\(host, privacy: .private)] 429 rate-limited, retrying in \(retryAfter)s (attempt \(attempt)/\(policy.maxAttempts))")
                    try await Task.sleep(nanoseconds: UInt64(retryAfter * 1_000_000_000))
                    lastError = NetworkError.rateLimited(retryAfter: retryAfter)
                    continue
                }

                // 5xx — transient server error
                if (500..<600).contains(http.statusCode), policy.retryOn5xx, attempt < policy.maxAttempts {
                    let delay = backoffDelay(attempt: attempt, policy: policy)
                    logger.warning("[\(host, privacy: .private)] HTTP \(http.statusCode), retrying in \(delay)s (attempt \(attempt)/\(policy.maxAttempts))")
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    lastError = NetworkError.httpError(http.statusCode)
                    continue
                }

                // Terminal non-2xx (4xx auth/not-found, or retries exhausted)
                throw NetworkError.httpError(http.statusCode)

            } catch let urlError as URLError {
                // Cancellation propagates immediately — never retry
                if urlError.code == .cancelled {
                    throw NetworkError.cancelled
                }
                // Timeout / network drop — retry if policy allows
                let isTransient = [.timedOut, .networkConnectionLost, .notConnectedToInternet,
                                   .dnsLookupFailed, .cannotFindHost, .cannotConnectToHost]
                    .contains(urlError.code)
                if isTransient, policy.retryOnTimeout, attempt < policy.maxAttempts {
                    let delay = backoffDelay(attempt: attempt, policy: policy)
                    logger.warning("[\(host, privacy: .private)] \(urlError.code.rawValue), retrying in \(delay)s (attempt \(attempt)/\(policy.maxAttempts))")
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    lastError = NetworkError.transport(credentialed ? URLError(urlError.code) : urlError)
                    continue
                }
                throw NetworkError.transport(credentialed ? URLError(urlError.code) : urlError)
            }
        }
        throw lastError
    }

    /// Exponential backoff with jitter. Bounded by `maxBackoffSeconds`.
    private func backoffDelay(attempt: Int, policy: RetryPolicy) -> Double {
        let base = policy.initialBackoffSeconds * pow(2.0, Double(attempt - 1))
        let bounded = min(base, policy.maxBackoffSeconds)
        let jitter = Double.random(in: 0...(bounded * 0.25))
        return bounded + jitter
    }

    /// Retry-After can be either a delta-seconds integer or an HTTP-date.
    /// We handle the integer form; HTTP-date form falls back to our backoff.
    private func parseRetryAfter(_ response: HTTPURLResponse) -> Double? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After") else { return nil }
        if let seconds = Double(raw.trimmingCharacters(in: .whitespaces)) {
            return min(seconds, 30) // cap to 30s — we don't want to block discovery forever
        }
        return nil
    }
}

/// Rich error taxonomy so callers can present actionable failure messages.
enum NetworkError: Error, LocalizedError {
    case invalidResponse
    case httpError(Int)
    case rateLimited(retryAfter: Double)
    case transport(URLError)
    case decodingError(Error)
    case encodingError(Error)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "Invalid response"
        case .httpError(let code): return "HTTP error \(code)"
        case .rateLimited(let retryAfter): return "Rate limited (retry-after: \(retryAfter)s)"
        case .transport(let err): return "Network error: \(err.localizedDescription)"
        case .decodingError(let error): return "Decoding error: \(error.localizedDescription)"
        case .encodingError(let error): return "Encoding error: \(error.localizedDescription)"
        case .cancelled: return "Request cancelled"
        }
    }
}
