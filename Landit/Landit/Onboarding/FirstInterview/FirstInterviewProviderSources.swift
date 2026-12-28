import Foundation

/// Inputs to `OnboardingViewModel.resolveFirstInterviewClient()`.
///
/// Every closure is Keychain-free except `makeCloud`, which the resolver calls
/// at most once, for a provider the user saved a key for, and only after the
/// user tapped Start. Tests replace the whole value (or `isReachable`) so the
/// resolver runs without network or a real Keychain.
@MainActor
struct FirstInterviewProviderSources {
    /// Cloud providers recorded as configured in UserDefaults (no Keychain read).
    var configuredCloud: @MainActor () -> [AIProvider]
    /// The user's explicit `.smart` provider from Settings, if any.
    var explicitSmartProvider: @MainActor () -> AIProvider?
    /// Local providers the user explicitly routed to, with the `.smart` model id.
    var explicitLocal: @MainActor () -> [(provider: AIProvider, modelID: String)]
    /// The `.smart` model id the router would use for a provider.
    var smartModelID: @MainActor (AIProvider) -> String
    /// Builds a cloud client from the Keychain. One logical Keychain read.
    var makeCloud: @MainActor (AIProvider) -> AIClientProtocol?
    /// Short health check for a local provider (3s GET).
    var isReachable: @Sendable (AIProvider) async -> Bool

    /// Production sources. `AIProviderRouter.shared` is read inside the
    /// closures, so building this value touches nothing.
    static func live() -> FirstInterviewProviderSources {
        make(router: { AIProviderRouter.shared },
             keychain: { KeychainService() },
             defaults: { .standard })
    }

    /// Sources backed by the given router, Keychain and defaults (tests pass
    /// the same fake Keychain to the router and here).
    static func live(router: AIProviderRouter,
                     keychain: KeychainServiceProtocol,
                     defaults: UserDefaults) -> FirstInterviewProviderSources {
        make(router: { router }, keychain: { keychain }, defaults: { defaults })
    }

    private static func make(router: @escaping @MainActor () -> AIProviderRouter,
                             keychain: @escaping @MainActor () -> KeychainServiceProtocol,
                             defaults: @escaping @MainActor () -> UserDefaults) -> FirstInterviewProviderSources {
        FirstInterviewProviderSources(
            configuredCloud: { KeychainService.configuredProviders(defaults: defaults()) },
            explicitSmartProvider: { router().explicitProvider(for: .smart) },
            explicitLocal: {
                let r = router()
                return AIProvider.localProviders
                    .filter { r.hasExplicitLocalRouting($0) }
                    .map { (provider: $0, modelID: r.model(provider: $0, tier: .smart).id) }
            },
            smartModelID: { router().model(provider: $0, tier: .smart).id },
            makeCloud: { provider in
                guard !provider.isLocal else { return nil }
                return AIClientFactory.make(provider, keychain: keychain())
            },
            isReachable: { provider in
                switch provider {
                case .ollama:   return await OllamaClient.isAvailable()
                case .lmStudio: return await LMStudioClient.isAvailable()
                default:        return false
                }
            }
        )
    }

    /// A client for a local provider. No Keychain, no network.
    static func makeLocalClient(_ provider: AIProvider) -> AIClientProtocol? {
        switch provider {
        case .ollama:   return OllamaClient()
        case .lmStudio: return LMStudioClient()
        default:        return nil
        }
    }
}
