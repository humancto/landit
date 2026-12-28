import Foundation
import Testing

// MARK: - Shared URLProtocol stub for local-AI tests (no network)
//
// Used by LocalAIProbeTests and LocalProviderClientTests. Everything lives
// under the `LocalAIStub` namespace so generic names (`routes`, `session()`)
// never collide with helpers in other test files.
//
// The routing table is process-global, so every suite that uses it must be
// nested in `LocalAIStubTests` (see below). That parent is `.serialized`,
// which serializes all nested suites against each other even when
// swift-testing runs suites in parallel (plain `swift test`, Xcode).

enum LocalAIStub {
    enum Reply: Sendable {
        case http(Int, String)
        case failure(URLError.Code)
    }

    /// Lock-guarded routing table and request log shared with the URLProtocol.
    final class Routes: @unchecked Sendable {
        typealias Handler = @Sendable (_ request: URLRequest, _ callIndex: Int) async -> Reply

        private let lock = NSLock()
        private var handlers: [String: Handler] = [:]
        private var calls: [String: Int] = [:]
        private var log: [URLRequest] = []

        func on(_ path: String, _ handler: @escaping Handler) {
            lock.withLock { handlers[path] = handler }
        }

        func reset() {
            lock.withLock { handlers = [:]; calls = [:]; log = [] }
        }

        var requestCount: Int { lock.withLock { log.count } }
        var requests: [URLRequest] { lock.withLock { log } }

        func begin(_ request: URLRequest) -> (Handler?, Int) {
            lock.withLock {
                let path = request.url?.path ?? ""
                let index = calls[path, default: 0]
                calls[path] = index + 1
                log.append(request)
                return (handlers[path], index)
            }
        }
    }

    static let routes = Routes()

    final class URLProtocolStub: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let request = self.request
            let (handler, index) = LocalAIStub.routes.begin(request)
            Task { @Sendable [self, request, handler, index] in
                let reply = await handler?(request, index) ?? .failure(.cannotConnectToHost)
                switch reply {
                case .failure(let code):
                    self.client?.urlProtocol(self, didFailWithError: URLError(code))
                case .http(let status, let body):
                    let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                                   httpVersion: nil, headerFields: nil)!
                    self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    self.client?.urlProtocol(self, didLoad: Data(body.utf8))
                    self.client?.urlProtocolDidFinishLoading(self)
                }
            }
        }

        override func stopLoading() {}
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        return URLSession(configuration: configuration)
    }

    static let ollamaPath = "/api/tags"
    static let lmStudioPath = "/v1/models"

    static func ollamaTags(_ names: [String], remote: [String] = []) -> String {
        let entries = names.map { #"{"name":"\#($0)","size":1}"# }
            + remote.map { #"{"name":"\#($0)","remote_host":"https://ollama.com:443","remote_model":"\#($0)"}"# }
        return #"{"models":[\#(entries.joined(separator: ","))]}"#
    }

    static func lmStudioModels(_ ids: [String]) -> String {
        let entries = ids.map { #"{"id":"\#($0)","object":"model"}"# }
        return #"{"data":[\#(entries.joined(separator: ","))],"object":"list"}"#
    }
}

/// Parent suite for every suite that touches `LocalAIStub.routes`. Nest new
/// suites with `extension LocalAIStubTests { @Suite struct … }`.
@Suite(.serialized)
struct LocalAIStubTests {}
