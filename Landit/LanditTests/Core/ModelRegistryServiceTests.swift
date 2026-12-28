import Foundation
import Testing
@testable import Landit

/// Mirrors the private on-disk cache shape of `ModelRegistryService`
/// (`ai.modelRegistry.v2`) so tests can write a legacy cache.
private struct LegacyModelCache: Codable {
    let models: [String: [FetchedModel]]
    let timestamps: [String: Date]
}

@MainActor
private func withRegistry(_ name: String, seed: ((UserDefaults) -> Void)? = nil,
                          _ body: (ModelRegistryService) -> Void) {
    let suite = "LanditTests.ModelRegistry.\(name)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defer { defaults.removePersistentDomain(forName: suite) }
    seed?(defaults)
    body(ModelRegistryService(defaults: defaults))
}

@Suite(.serialized) @MainActor
struct ModelRegistryServiceTests {

    @Test func emptyLocalListKeepsLastKnownModels() {
        withRegistry("empty") { registry in
            registry.applyLocalModels(["x:7b"], for: .ollama)
            registry.applyLocalModels([], for: .ollama)
            #expect(registry.cachedLocalModelIDs(for: .ollama) == ["x:7b"])
        }
    }

    @Test func newLocalListReplacesCache() {
        withRegistry("replace") { registry in
            registry.applyLocalModels(["x:7b"], for: .ollama)
            registry.applyLocalModels(["a:7b", "b:7b"], for: .ollama)
            #expect(registry.cachedLocalModelIDs(for: .ollama) == ["a:7b", "b:7b"])
            #expect(registry.models(for: .ollama).map(\.id) == ["a:7b", "b:7b"])
        }
    }

    @Test func onlyNonChatModelsEmptiesCache() {
        withRegistry("nonchat") { registry in
            registry.applyLocalModels(["x:7b"], for: .ollama)
            registry.applyLocalModels(["nomic-embed-text"], for: .ollama)
            #expect(!registry.hasCachedModels(for: .ollama))
            #expect(registry.cachedLocalModelIDs(for: .ollama).isEmpty)
        }
    }

    @Test func cloudModelsNeverReachTheCache() {
        withRegistry("cloud") { registry in
            registry.applyLocalModels(["gpt-oss:120b-cloud", "llama3.2:latest"], for: .ollama)
            #expect(registry.models(for: .ollama).map(\.id) == ["llama3.2:latest"])
        }
    }

    @Test func legacyUnfilteredCacheIsFilteredOnRead() throws {
        let legacy = LegacyModelCache(
            models: ["ollama": ["nomic-embed-text", "llama3.2:latest"].map {
                FetchedModel(id: $0, displayName: $0, description: nil,
                             inputTokenLimit: nil, outputTokenLimit: nil)
            }],
            timestamps: [:]
        )
        let data = try JSONEncoder().encode(legacy)
        withRegistry("legacy", seed: { defaults in
            // Current cache version, so init does not wipe the seeded cache.
            defaults.set(4, forKey: "ai.modelRegistry.v2.version")
            defaults.set(data, forKey: "ai.modelRegistry.v2")
        }) { registry in
            #expect(registry.models(for: .ollama).map(\.id) == ["llama3.2:latest"])
            #expect(registry.cachedLocalModelIDs(for: .ollama) == ["llama3.2:latest"])
            #expect(registry.hasCachedModels(for: .ollama))
        }
    }

    @Test func legacyCacheOfOnlyEmbeddingsCountsAsEmpty() throws {
        let legacy = LegacyModelCache(
            models: ["ollama": [FetchedModel(id: "nomic-embed-text", displayName: "Nomic",
                                             description: nil, inputTokenLimit: nil,
                                             outputTokenLimit: nil)]],
            timestamps: [:]
        )
        let data = try JSONEncoder().encode(legacy)
        withRegistry("legacy-embed", seed: { defaults in
            defaults.set(4, forKey: "ai.modelRegistry.v2.version")
            defaults.set(data, forKey: "ai.modelRegistry.v2")
        }) { registry in
            #expect(!registry.hasCachedModels(for: .ollama))
            #expect(registry.models(for: .ollama) == AIProvider.ollama.builtInModels)
        }
    }

    @Test func localModelsAreNeverLiveTier() {
        withRegistry("live") { registry in
            registry.applyLocalModels(["some-live-model:7b", "qwen2.5:32b"], for: .ollama)
            let tiers = Dictionary(uniqueKeysWithValues: registry.models(for: .ollama).map { ($0.id, $0.tier) })
            #expect(tiers["some-live-model:7b"] == .fast)
            #expect(tiers["qwen2.5:32b"] == .smart)
        }
    }

    @Test func applyLocalModelsIgnoresCloudProviders() {
        withRegistry("cloud-provider") { registry in
            registry.applyLocalModels(["gpt-5"], for: .openai)
            #expect(!registry.hasCachedModels(for: .openai))
        }
    }
}
