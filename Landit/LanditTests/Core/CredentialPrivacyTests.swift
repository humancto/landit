import Foundation
import Testing
@testable import Landit

@Suite struct CredentialPrivacyTests {
    @Test @MainActor func savingAdzunaUsesOneItemAndNeverMixesPairs() throws {
        let storage = MockKeychainService()
        let model = SourcesConfigViewModel()
        let pair = AdzunaCredentials(appId: "first", appKey: UUID().uuidString)
        try model.saveAdzunaKeys(appId: " first\n", appKey: " \(pair.appKey) ", in: storage)
        #expect(model.hasAdzunaKeys)
        #expect(try AdzunaCredentials.load(from: storage) == pair)
        #expect(try storage.get("adzuna_app_id") == nil)
        #expect(try storage.get("adzuna_app_key") == nil)
        #expect(throws: SourceCredentialError.self) {
            try model.saveAdzunaKeys(appId: "other", appKey: "\n ", in: storage)
        }
        #expect(throws: Denied.self) {
            try model.saveAdzunaKeys(appId: "other", appKey: UUID().uuidString, in: RestrictedStorage(base: storage))
        }
        #expect(try AdzunaCredentials.load(from: storage) == pair)
        try model.removeAdzunaKeys(from: storage)
        #expect(try AdzunaCredentials.load(from: storage) == nil)
        #expect(!model.hasAdzunaKeys)
    }

    @Test @MainActor func legacyAdzunaAndPartialRemovalAreRecoverable() throws {
        let storage = MockKeychainService()
        let model = SourcesConfigViewModel()
        let old = AdzunaCredentials(appId: "old", appKey: UUID().uuidString)
        try storage.set(old.appId, key: "adzuna_app_id")
        model.checkCredentials(in: storage)
        #expect(model.adzunaStatus == .unavailable)
        try storage.set(old.appKey, key: "adzuna_app_key")
        #expect(try AdzunaCredentials.load(from: storage) == old)
        let updated = AdzunaCredentials(appId: "new", appKey: UUID().uuidString)
        try updated.save(to: storage)
        #expect(throws: SourceCredentialError.self) {
            try model.removeAdzunaKeys(from: RestrictedStorage(base: storage))
        }
        #expect(model.adzunaStatus == .unavailable)
        #expect(try AdzunaCredentials.load(from: storage) == updated)
        try model.removeAdzunaKeys(from: storage)
        #expect(try AdzunaCredentials.load(from: storage) == nil)
        #expect(try storage.get("adzuna_app_key") == nil)
        #expect(try storage.get("adzuna_app_id") == nil)
    }

    @Test @MainActor func failedSerpApiReplacementAndUnverifiedRemoval() throws {
        let id = "Landit.CredentialTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let storage = MockKeychainService()
        let model = SourcesConfigViewModel()
        let old = UUID().uuidString
        try model.saveSerpApiKey(old, in: storage)
        model.setSerpApiEnabled(true, defaults: defaults)
        #expect(throws: SourceCredentialError.self) { try model.saveSerpApiKey(" ", in: storage) }
        let restricted = RestrictedStorage(base: storage)
        #expect(throws: Denied.self) { try model.saveSerpApiKey(UUID().uuidString, in: restricted) }
        #expect(try storage.get("serpapi_key") == old)
        #expect(throws: SourceCredentialError.self) {
            try model.removeSerpApiKey(from: restricted, defaults: defaults)
        }
        #expect(model.hasSerpApiKey && !model.serpApiEnabled)
        #expect(!defaults.bool(forKey: "landit.serpapi.enabled"))
        try model.removeSerpApiKey(from: storage, defaults: defaults)
        #expect(!model.hasSerpApiKey)
        #expect(try storage.get("serpapi_key") == nil)
    }

    @Test @MainActor func deniedKeychainAccessDoesNotErasePresenceMetadata() throws {
        let id = "Landit.CredentialTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        KeychainService.setProviderConfigured(.gemini, configured: true, defaults: defaults)
        let locked = RestrictedStorage(base: MockKeychainService(), denyReads: true)
        let settings = SettingsViewModel()
        settings.loadKeyStatuses(from: locked, defaults: defaults)
        #expect(settings.keyStatuses[.gemini] == nil)
        #expect(KeychainService.configuredProviders(defaults: defaults) == [.gemini])
        let model = SourcesConfigViewModel()
        model.checkCredentials(in: locked)
        #expect(model.adzunaStatus == .unavailable)
        #expect(model.serpApiKeyStatus == .unavailable)
    }

    @Test @MainActor func settingsKeepOnlyPresenceAndRequireExplicitRemoval() throws {
        let id = "Landit.CredentialTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let storage = MockKeychainService()
        try storage.setAPIKey(UUID().uuidString, for: .gemini)
        let settings = SettingsViewModel()
        settings.apiKeys[.gemini] = "discarded draft"
        settings.loadKeyStatuses(from: storage, defaults: defaults)
        #expect(settings.apiKeys.isEmpty)
        #expect(settings.keyStatuses[.gemini] == true)
        #expect(settings.keyStatuses[.openai] == false)
        settings.removeKey(for: .gemini, from: storage, defaults: defaults)
        #expect(settings.keyStatuses[.gemini] == false)
        #expect(try storage.getAPIKey(for: .gemini) == nil)
        #expect(KeychainService.configuredProviders(defaults: defaults).isEmpty)
    }

    @Test func liveCredentialIsOnlyInHandshakeHeader() throws {
        let value = UUID().uuidString
        let request = try GeminiLiveClient.handshakeRequest(apiKey: value)
        let url = try #require(request.url)
        #expect(url.scheme == "wss")
        #expect(url.host == "generativelanguage.googleapis.com")
        #expect(url.query == nil)
        #expect(!url.absoluteString.contains(value))
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == value)
        #expect(!DiagnosticsRedactor.redact("x-goog-api-key: \(value)").contains(value))
    }

    @Test func privateSessionDoesNotCachePersistOrFollowRedirects() async throws {
        let session = CredentialSession.make()
        defer { session.invalidateAndCancel() }
        let config = session.configuration
        #expect(config.urlCache == nil)
        #expect(config.httpCookieStorage == nil)
        #expect(config.urlCredentialStorage == nil)
        #expect(!config.httpShouldSetCookies)
        let delegate = try #require(session.delegate as? CredentialSession)
        let origin = try #require(URL(string: "https://origin.invalid"))
        let other = try #require(URL(string: "https://other.invalid"))
        let response = try #require(HTTPURLResponse(
            url: origin, statusCode: 302, httpVersion: nil, headerFields: ["Location": other.absoluteString]
        ))
        let task = session.dataTask(with: origin)
        defer { task.cancel() }
        let redirected = await delegate.urlSession(
            session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: other)
        )
        #expect(redirected == nil)
    }

    @Test func providerFailureNeverRetainsEchoedKeysOrPrompts() throws {
        let value = UUID().uuidString
        let body = try JSONSerialization.data(withJSONObject: ["error": ["message": value]])
        for status in [400, 401, 403, 404, 500] {
            let error = AIClientError.providerFailure(status: status, body: body)
            #expect(!String(reflecting: error).contains(value))
            #expect(!error.localizedDescription.contains(value))
        }
        let invalid = AIClientError.providerFailure(status: 400, body: Data("API_KEY_INVALID \(value)".utf8))
        guard case .serverError(400, "API_KEY_INVALID") = invalid else {
            Issue.record("Invalid-key classification must survive removal of untrusted provider content")
            return
        }
    }

    @Test func jobCredentialsDoNotReachFailures() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CredentialFailureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let network = NetworkManager(session: session)
        let value = UUID().uuidString
        let url = try #require(URL(string: "https://jobs.invalid/search?app_key=\(value)"))
        do {
            _ = try await network.getCredentialedData(url, policy: .none)
            Issue.record("Expected stub failure")
        } catch NetworkError.transport(let error) {
            #expect(error.code == .badServerResponse)
            #expect(error.failingURL == nil)
            #expect(!error.localizedDescription.contains(value))
        }
    }
}

private struct Denied: Error {}

/// Simulates write failures, locked reads and a deletion that appears to
/// succeed while an older credential is still accessible.
private struct RestrictedStorage: KeychainServiceProtocol {
    let base: MockKeychainService
    var denyReads = false
    func get(_ key: String) throws -> String? {
        if denyReads { throw Denied() }
        return try base.get(key)
    }
    func set(_ value: String, key: String) throws { throw Denied() }
    func delete(_ key: String) throws {}
}

private final class CredentialFailureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        let error = URLError(.badServerResponse, userInfo: [
            NSURLErrorFailingURLStringErrorKey: url, NSLocalizedDescriptionKey: url
        ])
        client?.urlProtocol(self, didFailWithError: error)
    }

    override func stopLoading() {}
}
