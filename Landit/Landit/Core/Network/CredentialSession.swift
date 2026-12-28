import Foundation

/// Isolate credentials and prompts from the normal browsing cache.
/// Never forward a key or a local model request to a redirect target.
final class CredentialSession: NSObject, URLSessionTaskDelegate {
    static let shared = make()

    static func make(configuration config: URLSessionConfiguration = .ephemeral) -> URLSession {
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: CredentialSession(), delegateQueue: nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
