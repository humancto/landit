import Foundation
import Testing
@testable import Landit

// MARK: - Test helpers (stub transport lives in LocalAIStub.swift)

/// Opens once; every waiter (before or after `open`) then proceeds.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var arrived = false
    private var arrivalWaiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        arrived = true
        arrivalWaiters.forEach { $0.resume() }
        arrivalWaiters.removeAll()
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Returns once some request is parked at this gate.
    func untilArrived() async {
        if arrived { return }
        await withCheckedContinuation { arrivalWaiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

@MainActor
private final class TestClock {
    var current = Date(timeIntervalSince1970: 1_000_000)
}

// MARK: - Tests

extension LocalAIStubTests {
    @Suite(.serialized) @MainActor
    struct LocalAIProbeTests {

        private func withProbe(_ name: String,
                               clock: TestClock = TestClock(),
                               _ body: (LocalAIProbe, ModelRegistryService) async throws -> Void) async rethrows {
            LocalAIStub.routes.reset()
            defer { LocalAIStub.routes.reset() }
            let suite = "LanditTests.LocalAIProbe.\(name)"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            defer { defaults.removePersistentDomain(forName: suite) }
            let registry = ModelRegistryService(defaults: defaults)
            let probe = LocalAIProbe(session: LocalAIStub.session(), registry: registry,
                                     now: { clock.current }, retryDelay: .zero)
            try await body(probe, registry)
        }

        @Test func pickerPreservesTagsAcrossProvidersAndHonorsExplicitChoice() async {
            await withProbe("picker") { probe, registry in
                let ids = ["qwen3:8b", "gemma4:e2b", "qwen3:4b", "mistral:7b", "phi4-mini", "gemma4:e4b"]
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in
                    .http(200, LocalAIStub.ollamaTags(ids + ["", "gemma4:e4b", "gemma4:cloud", "embed-v2"],
                                                      remote: ["remote-example"]))
                }
                LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in
                    .http(200, LocalAIStub.lmStudioModels(["gemma4:e4b"]))
                }
                await probe.probe()
                let gemma = LocalAIDetectionChoice(provider: .ollama, modelID: "gemma4:e4b")
                let other = LocalAIDetectionChoice(provider: .lmStudio, modelID: "gemma4:e4b")
                #expect(probe.choices.count == 7)
                #expect(probe.choices.last == other)
                #expect(registry.models(for: .ollama).map(\.name) == ids)
                #expect(probe.suggestion(preferred: nil) == gemma)
                #expect(probe.suggestion(preferred: other) == other)
                #expect(probe.best?.modelID == "qwen3:8b")
            }
        }

        @Test func registryRefreshAlsoExcludesDisguisedRemoteModels() async {
            await withProbe("alias") { _, _ in
                let defaults = UserDefaults(suiteName: "LanditTests.LocalAIProbe.alias")!
                let registry = ModelRegistryService(defaults: defaults, session: LocalAIStub.session())
                registry.applyLocalModels(["example:latest"], for: .ollama)
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in
                    .http(200, LocalAIStub.ollamaTags([], remote: ["example:latest"]))
                }
                await registry.fetchLocalModels(for: .ollama)
                #expect(registry.cachedLocalModelIDs(for: .ollama).isEmpty)
            }
        }

        @Test func pickerRejectsMissingOrRemovedModelAndKeepsSavedPreferences() async {
            await withProbe("removed") { probe, _ in
                let suite = "LanditTests.LocalAIProbe.removed"
                let defaults = UserDefaults(suiteName: suite)!
                let router = AIProviderRouter(keychain: MockKeychainService(), defaults: defaults)
                let choice = LocalAIDetectionChoice(provider: .ollama, modelID: "gemma4:e4b")
                #expect(!probe.selectForText(choice, router: router))
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in
                    .http(200, LocalAIStub.ollamaTags([choice.modelID, "qwen3:8b"]))
                }
                await probe.probe()
                #expect(probe.selectForText(choice, router: router))
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in
                    .http(200, LocalAIStub.ollamaTags(["qwen3:8b"]))
                }
                await probe.probe(force: true)
                #expect(!probe.selectForText(choice, router: router))
                #expect(probe.suggestion(preferred: choice)?.modelID == "qwen3:8b")
                #expect(router.localTextChoice == choice)
                router.setProvider(.openai, for: .coach)
                #expect(router.localTextChoice == nil)
                router.setProvider(nil, for: .coach)
                #expect(router.localTextChoice == choice)
                router.clearLocalRouting()
                #expect(router.localTextChoice == nil)
            }
        }

        @Test func ollamaWithModelsIsDetected() async {
            LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(200, LocalAIStub.ollamaTags(["llama3.2:latest", "mistral:7b"])) }
            let outcome = await LocalAIProbe.probeOllama(session: LocalAIStub.session())
            #expect(outcome == .detected(LocalAIDetection(provider: .ollama,
                                                          models: ["llama3.2:latest", "mistral:7b"],
                                                          reportedCount: 2, onlyCloudModels: false)))
            LocalAIStub.routes.reset()
        }

        @Test func ollamaNotRunningIsUnreachable() async {
            LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .failure(.cannotConnectToHost) }
            #expect(await LocalAIProbe.probeOllama(session: LocalAIStub.session()) == .unreachable)
            LocalAIStub.routes.reset()
        }

        @Test func ollamaErrorOrGarbageIsNotDetected() async {
            LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(500, "{}") }
            #expect(await LocalAIProbe.probeOllama(session: LocalAIStub.session()) == .notServing)
            LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(200, "<html>not ollama</html>") }
            #expect(await LocalAIProbe.probeOllama(session: LocalAIStub.session()) == .notServing)
            LocalAIStub.routes.reset()
        }

        @Test func ollamaWithNoModelsIsDetectedEmpty() async {
            LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(200, #"{"models":[]}"#) }
            let outcome = await LocalAIProbe.probeOllama(session: LocalAIStub.session())
            #expect(outcome == .detected(LocalAIDetection(provider: .ollama, models: [],
                                                          reportedCount: 0, onlyCloudModels: false)))
            LocalAIStub.routes.reset()
        }

        @Test func ollamaCloudModelsAreDropped() async {
            await withProbe("cloud") { probe, registry in
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in
                    .http(200, LocalAIStub.ollamaTags(["gpt-oss:120b-cloud", "llama3.2:latest"], remote: ["deepseek-v3.1:671b"]))
                }
                await probe.probe()
                #expect(probe.detection(for: .ollama)?.models == ["llama3.2:latest"])
                #expect(probe.best == LocalAIDetectionChoice(provider: .ollama, modelID: "llama3.2:latest"))
                #expect(registry.cachedLocalModelIDs(for: .ollama) == ["llama3.2:latest"])
            }

            await withProbe("cloud-only") { probe, registry in
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in
                    .http(200, LocalAIStub.ollamaTags(["qwen3-coder:480b-cloud"], remote: ["deepseek-v3.1:671b"]))
                }
                await probe.probe()
                let found = probe.detection(for: .ollama)
                #expect(found?.models == [])
                #expect(found?.onlyCloudModels == true)
                #expect(probe.best == nil)
                #expect(!registry.hasCachedModels(for: .ollama))
            }
        }

        @Test func requestsUseShortTimeoutAndRightEndpoints() async {
            await withProbe("endpoints") { probe, _ in
                await probe.probe()
                let urls = Set(LocalAIStub.routes.requests.compactMap { $0.url?.absoluteString })
                #expect(urls == ["http://localhost:11434/api/tags", "http://localhost:1234/v1/models"])
                #expect(LocalAIStub.routes.requests.allSatisfy { $0.timeoutInterval == 1.5 })
                let session = LocalAIProbe.makeSession()
                defer { session.invalidateAndCancel() }
                #expect(session.delegate is CredentialSession)
                let configuration = session.configuration
                #expect(configuration.urlCache == nil)
                #expect(configuration.httpCookieStorage == nil)
                #expect(configuration.urlCredentialStorage == nil)
                #expect(configuration.timeoutIntervalForRequest == 1.5)
                // The session-wide cap must not cut the forced 3s retry short.
                #expect(configuration.timeoutIntervalForResource >= LocalAIProbe.retryTimeout)
            }
        }

        @Test func probeUpdatesRegistryAndState() async {
            await withProbe("registry") { probe, registry in
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(200, LocalAIStub.ollamaTags(["nomic-embed-text", "qwen3:4b"])) }
                #expect(probe.state == .idle)
                await probe.probe()
                #expect(registry.hasCachedModels(for: .ollama))
                #expect(registry.cachedLocalModelIDs(for: .ollama) == ["qwen3:4b"])
                #expect(!registry.hasCachedModels(for: .lmStudio))
                #expect(probe.state == .finished([
                    LocalAIDetection(provider: .ollama, models: ["qwen3:4b"], reportedCount: 2, onlyCloudModels: false),
                ]))
                #expect(probe.lastProbed != nil)
                #expect(!probe.isProbing)
            }
        }

        @Test func noLocalAIFinishesEmpty() async {
            await withProbe("none") { probe, _ in
                await probe.probe()
                #expect(probe.state == .finished([]))
                #expect(probe.best == nil)
            }
        }

        @Test func ollamaWinsOverLMStudio() async {
            await withProbe("both") { probe, _ in
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in .http(200, LocalAIStub.ollamaTags(["mistral:7b"])) }
                LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in .http(200, LocalAIStub.lmStudioModels(["qwen3-4b", "text-embedding-nomic-embed-text-v1.5"])) }
                await probe.probe()
                #expect(probe.best == LocalAIDetectionChoice(provider: .ollama, modelID: "mistral:7b"))
                #expect(probe.detection(for: .lmStudio)?.models == ["qwen3-4b"])
            }
        }

        @Test func lmStudioAloneIsChosen() async {
            await withProbe("lmstudio") { probe, _ in
                LocalAIStub.routes.on(LocalAIStub.lmStudioPath) { _, _ in .http(200, LocalAIStub.lmStudioModels(["qwen3-4b"])) }
                await probe.probe()
                #expect(probe.best == LocalAIDetectionChoice(provider: .lmStudio, modelID: "qwen3-4b"))
            }
        }

        @Test func concurrentProbesShareOneRequestPair() async {
            await withProbe("merge") { probe, _ in
                let gate = Gate()
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in
                    await gate.wait()
                    return .http(200, LocalAIStub.ollamaTags(["llama3.2:latest"]))
                }
                // Both callers are enqueued on the main actor before the test
                // suspends. The first assigns `inFlight` before its first await,
                // so the second merges into it.
                let first = Task { await probe.probe() }
                let second = Task { await probe.probe() }
                await gate.untilArrived()
                await gate.open()
                await first.value
                await second.value
                #expect(LocalAIStub.routes.requestCount == 2)
                #expect(probe.best?.modelID == "llama3.2:latest")
            }
        }

        @Test func forcedProbeSupersedesStaleProbe() async {
            let clock = TestClock()
            await withProbe("supersede", clock: clock) { probe, registry in
                let gate = Gate()
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, index in
                    if index == 0 {
                        await gate.wait()
                        return .http(200, LocalAIStub.ollamaTags(["old:7b"]))
                    }
                    return .http(200, LocalAIStub.ollamaTags(["new:7b"]))
                }
                let stale = Task { await probe.probe() }
                await gate.untilArrived()

                clock.current = clock.current.addingTimeInterval(1)
                await probe.probe(force: true)
                #expect(probe.detection(for: .ollama)?.models == ["new:7b"])

                await gate.open()
                await stale.value
                #expect(LocalAIStub.routes.requestCount == 4)
                #expect(probe.detection(for: .ollama)?.models == ["new:7b"])
                #expect(registry.cachedLocalModelIDs(for: .ollama) == ["new:7b"])
            }
        }

        @Test func forcedProbeWithinGraceMerges() async {
            await withProbe("grace") { probe, _ in
                let gate = Gate()
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, _ in
                    await gate.wait()
                    return .http(200, LocalAIStub.ollamaTags(["llama3.2:latest"]))
                }
                let first = Task { await probe.probe() }
                await gate.untilArrived()
                let forced = Task { await probe.probe(force: true) }
                await Task.yield()
                await gate.open()
                await first.value
                await forced.value
                #expect(LocalAIStub.routes.requestCount == 2)
            }
        }

        @Test func forcedProbeRetriesOnceWhenNothingAnswers() async {
            await withProbe("retry") { probe, _ in
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, index in
                    index == 0 ? .failure(.timedOut) : .http(200, LocalAIStub.ollamaTags(["llama3.2:latest"]))
                }
                await probe.probe(force: true)
                #expect(probe.best?.modelID == "llama3.2:latest")
                #expect(LocalAIStub.routes.requestCount == 4)
                let retryTimeouts = LocalAIStub.routes.requests.suffix(2).map(\.timeoutInterval)
                #expect(retryTimeouts == [3, 3])
            }

            await withProbe("no-retry") { probe, _ in
                LocalAIStub.routes.on(LocalAIStub.ollamaPath) { _, index in
                    index == 0 ? .failure(.timedOut) : .http(200, LocalAIStub.ollamaTags(["llama3.2:latest"]))
                }
                await probe.probe()
                #expect(probe.best == nil)
                #expect(LocalAIStub.routes.requestCount == 2)
            }
        }
    }
}
