import Foundation
import KeychainAccess

protocol KeychainServiceProtocol: Sendable {
    func get(_ key: String) throws -> String?
    func set(_ value: String, key: String) throws
    func delete(_ key: String) throws
}

final class KeychainService: KeychainServiceProtocol, @unchecked Sendable {
    /// Human-readable service name shown by macOS in Keychain dialogs.
    /// Keep the old bundle identifier as a fallback so existing installations
    /// can continue to read credentials saved by earlier Landit releases.
    static let serviceIdentifier = "Landit API Credentials"
    static let legacyServiceIdentifier = "com.landit.app"
    static let configuredProvidersDefaultsKey = "landit.keychain.configuredProviders.v1"

    static let displayLabel = "Landit API Credentials"
    static let displayComment = "API keys and service credentials entered in Landit. Stored locally on this Mac."
    static let defaultOperationPrompt = "Landit is accessing a credential you saved in Settings. Your Mac password is handled by macOS and is never given to Landit."

    private let keychain: Keychain
    private let legacyKeychain: Keychain?

    init(service: String = KeychainService.serviceIdentifier,
         operationPrompt: String? = KeychainService.defaultOperationPrompt) {
        self.keychain = Self.makeKeychain(service: service, operationPrompt: operationPrompt)
        self.legacyKeychain = service == Self.serviceIdentifier
            ? Self.makeKeychain(service: Self.legacyServiceIdentifier, operationPrompt: operationPrompt)
            : nil
    }

    func get(_ key: String) throws -> String? {
        if let value = try keychain.get(key) {
            return value
        }
        return try legacyKeychain?.get(key)
    }

    func set(_ value: String, key: String) throws {
        try keychain.set(value, key: key)
    }

    func delete(_ key: String) throws {
        // KeychainAccess treats a missing item as success. Remove the fallback
        // first so a denied deletion cannot reactivate a superseded credential.
        try legacyKeychain?.remove(key)
        try keychain.remove(key)
    }

    private static func makeKeychain(service: String, operationPrompt: String?) -> Keychain {
        var configured = Keychain(service: service)
            .label(displayLabel)
            .comment(displayComment)

        if let operationPrompt {
            configured = configured.authenticationPrompt(operationPrompt)
        }
        return configured
    }

    static func operationPrompt(for provider: AIProvider, action: String) -> String {
        "Landit is \(action) the \(provider.displayName) API key you saved. The key stays in your macOS Keychain and is used only for the selected Landit feature."
    }

    static func configuredProviders(defaults: UserDefaults = .standard) -> [AIProvider] {
        let configured = Set(defaults.stringArray(forKey: configuredProvidersDefaultsKey) ?? [])
        return AIProvider.cloudProviders.filter { configured.contains($0.rawValue) }
    }

    static func setProviderConfigured(_ provider: AIProvider,
                                      configured: Bool,
                                      defaults: UserDefaults = .standard) {
        var providers = Set(defaults.stringArray(forKey: configuredProvidersDefaultsKey) ?? [])
        if configured {
            providers.insert(provider.rawValue)
        } else {
            providers.remove(provider.rawValue)
        }
        defaults.set(providers.sorted(), forKey: configuredProvidersDefaultsKey)
    }
}

/// New pairs share one Keychain item. The old split entries remain readable
/// until the user explicitly removes them, including on a partial old save.
struct AdzunaCredentials: Codable, Equatable {
    let appId: String
    let appKey: String

    private static let account = "adzuna_credentials_v1"
    private static let oldID = "adzuna_app_id"
    private static let oldKey = "adzuna_app_key"

    static func load(from storage: any KeychainServiceProtocol) throws -> Self? {
        if let record = try storage.get(account) {
            let pair = try JSONDecoder().decode(Self.self, from: Data(record.utf8))
            guard pair.isComplete else { throw SourceCredentialError.incomplete }
            return pair
        }
        let id = try storage.get(oldID)
        let key = try storage.get(oldKey)
        guard id != nil || key != nil else { return nil }
        let pair = Self(appId: id ?? "", appKey: key ?? "")
        guard pair.isComplete else { throw SourceCredentialError.incomplete }
        return pair
    }

    private var isComplete: Bool {
        !appId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func save(to storage: any KeychainServiceProtocol) throws {
        guard isComplete else { throw SourceCredentialError.incomplete }
        let record = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        try storage.set(record, key: Self.account)
    }

    static func remove(from storage: any KeychainServiceProtocol) throws {
        // Do not fall back to an old pair if legacy cleanup fails.
        for key in [oldKey, oldID, account] {
            try storage.removeAndVerify(key)
        }
    }
}

enum SourceCredentialError: Error {
    case incomplete, removalFailed
}

extension KeychainServiceProtocol {
    func removeAndVerify(_ key: String) throws {
        try delete(key)
        guard try get(key) == nil else { throw SourceCredentialError.removalFailed }
    }
}

// MARK: - API Key helpers

extension KeychainServiceProtocol {
    func getAPIKey(for provider: AIProvider) throws -> String? {
        try get("api_key_\(provider.rawValue)")
    }

    func setAPIKey(_ key: String, for provider: AIProvider) throws {
        try set(key, key: "api_key_\(provider.rawValue)")
    }

    func deleteAPIKey(for provider: AIProvider) throws {
        try delete("api_key_\(provider.rawValue)")
    }
}

// MARK: - Mock for testing

final class MockKeychainService: KeychainServiceProtocol, @unchecked Sendable {
    private var store: [String: String] = [:]

    func get(_ key: String) throws -> String? {
        store[key]
    }

    func set(_ value: String, key: String) throws {
        store[key] = value
    }

    func delete(_ key: String) throws {
        store.removeValue(forKey: key)
    }
}
