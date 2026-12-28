import Foundation

/// A legacy database can have scheduling enabled by default. Only this Mac's
/// explicit preferences can authorize a network task. Backups don't grant it.
enum AutomationConsent {
    static let discoveryKey = "landit.automation.discovery"
    static let scoringKey = "landit.automation.scoringProvider"

    static func discoveryAllowed(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: discoveryKey)
    }

    static func scoringProvider(in defaults: UserDefaults = .standard) -> AIProvider? {
        AIProvider(rawValue: defaults.string(forKey: scoringKey) ?? "")
    }

    @MainActor
    static func allowsScoring(_ provider: AIProvider, in defaults: UserDefaults = .standard) -> Bool {
        scoringProvider(in: defaults) == provider && AIProviderRouter.shared.resolve(feature: .scoring).provider == provider
    }
}
