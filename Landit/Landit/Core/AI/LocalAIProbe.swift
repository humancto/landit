import Foundation
import os

/// A local AI server that answered its model-list endpoint with HTTP 200.
struct LocalAIDetection: Sendable, Equatable {
    let provider: AIProvider
    /// Chat-capable, on-device model ids (see `LocalModelFilter`). May be empty.
    let models: [String]
    /// How many models the server listed before any filtering.
    let reportedCount: Int
    /// True when the server listed models but every one of them was a cloud
    /// model (Ollama `-cloud` / remote entries), so nothing runs on this Mac.
    let onlyCloudModels: Bool
}

/// A model tag is only unique within its server.
struct LocalAIDetectionChoice: Sendable, Hashable {
    let provider: AIProvider
    let modelID: String
}

enum LocalAIProbeState: Equatable {
    case idle
    case probing
    /// Only providers that answered HTTP 200, including those with no chat models.
    case finished([LocalAIDetection])
}

/// Result of probing one endpoint.
enum LocalAIEndpointOutcome: Sendable, Equatable {
    case detected(LocalAIDetection)
    /// Something answered, but not with a usable model list (non-200, bad JSON).
    case notServing
    /// Transport failure: nothing listening, timeout, connection refused.
    case unreachable
}

/// Detects Ollama (localhost:11434) and LM Studio (localhost:1234) with short
/// timeouts and publishes what it found. Shared singleton, never @Environment.
///
/// Every probe that completes also refreshes `ModelRegistryService`, so model
/// pickers and the router see the same installed models as the onboarding card.
@MainActor
@Observable
final class LocalAIProbe {
    static let shared = LocalAIProbe()

    // MARK: Constants

    nonisolated static let requestTimeout: TimeInterval = 1.5
    /// Timeout for the one retry a forced probe makes, for a cold-starting server.
    nonisolated static let retryTimeout: TimeInterval = 3
    /// A forced probe replaces an in-flight probe older than this.
    nonisolated static let supersedeAfter: TimeInterval = 0.5

    nonisolated static let ollamaTagsURL = URL(string: "http://localhost:11434/api/tags")!
    nonisolated static let lmStudioModelsURL = URL(string: "http://localhost:1234/v1/models")!

    // Guided-setup copy shown when no local AI is found.
    nonisolated static let installCommand = "brew install ollama"
    nonisolated static let downloadURL = URL(string: "https://ollama.com/download")!
    nonisolated static let recommendedPullCommand = "ollama pull llama3.2"
    nonisolated static let recommendedModelSizeLabel = "about 2 GB download"
    nonisolated static let ramNote = "Needs a Mac with at least 8 GB of RAM"

    // MARK: Observable state

    private(set) var state: LocalAIProbeState = .idle
    private(set) var lastProbed: Date?
    private(set) var isProbing = false

    // MARK: Private

    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let registry: ModelRegistryService
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let retryDelay: Duration
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored private var inFlightStarted: Date?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let logger = Logger(subsystem: "com.landit.app", category: "LocalAIProbe")

    init(session: URLSession = LocalAIProbe.makeSession(),
         registry: ModelRegistryService = .shared,
         now: @escaping () -> Date = Date.init,
         retryDelay: Duration = .milliseconds(1500)) {
        self.session = session
        self.registry = registry
        self.now = now
        self.retryDelay = retryDelay
    }

    /// Ephemeral, uncached session that gives up quickly on a silent localhost.
    nonisolated static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        // The resource timeout caps every request on the session, so it must
        // allow the forced path's longer retry; per-request timeouts (1.5s)
        // still fire first on normal probes.
        configuration.timeoutIntervalForResource = retryTimeout
        configuration.waitsForConnectivity = false
        return CredentialSession.make(configuration: configuration)
    }

    // MARK: Derived

    var detections: [LocalAIDetection] {
        if case .finished(let found) = state { return found }
        return []
    }

    func detection(for provider: AIProvider) -> LocalAIDetection? {
        detections.first { $0.provider == provider }
    }

    /// Ollama before LM Studio; `LocalModelFilter.best` within a provider.
    var best: LocalAIDetectionChoice? {
        for provider in [AIProvider.ollama, .lmStudio] {
            if let found = detection(for: provider), let id = LocalModelFilter.best(found.models) {
                return LocalAIDetectionChoice(provider: provider, modelID: id)
            }
        }
        return nil
    }

    var choices: [LocalAIDetectionChoice] {
        detections.flatMap { server in
            server.models.map { LocalAIDetectionChoice(provider: server.provider, modelID: $0) }
        }
    }

    /// Suggest Gemma 4 in the chooser without changing existing automatic routing.
    func suggestion(preferred: LocalAIDetectionChoice?) -> LocalAIDetectionChoice? {
        if let preferred, choices.contains(preferred) { return preferred }
        guard let best else { return nil }
        return choices.first {
            let parts = LocalModelFilter.Parts($0.modelID)
            return $0.provider == best.provider && parts.matches(family: "gemma4") && !parts.isExcluded
        } ?? best
    }

    /// A selection from an old menu must not be applied after a server refresh.
    func selectForText(_ choice: LocalAIDetectionChoice, router: AIProviderRouter) -> Bool {
        guard !isProbing, choices.contains(choice) else { return false }
        router.routeAllFeatures(to: choice.provider, modelID: choice.modelID)
        return true
    }

    // MARK: Probe

    /// Probe both endpoints. Concurrent calls share one probe. A forced call
    /// (user clicked "Check again" / "Refresh") replaces an in-flight probe
    /// older than `supersedeAfter`, and retries once with a longer timeout when
    /// both endpoints are unreachable, so a just-started `ollama serve` is seen.
    func probe(force: Bool = false) async {
        // ORDERING RULE: everything from here to `inFlight = task` must stay
        // synchronous. No logging, `Task.yield`, or other `await` may come
        // before the assignment, or two concurrent callers could both start a
        // probe. LocalAIProbeTests' merge test depends on this.
        if let current = inFlight {
            let isOld = inFlightStarted.map { now().timeIntervalSince($0) > Self.supersedeAfter } ?? false
            if !(force && isOld) {
                await current.value
                return
            }
        }

        generation += 1
        let myGeneration = generation
        let session = self.session
        let retryDelay = self.retryDelay
        isProbing = true
        if state == .idle { state = .probing }

        let task = Task { [weak self] in
            async let ollamaProbe = Self.probeOllama(session: session)
            async let lmStudioProbe = Self.probeLMStudio(session: session)
            var ollama = await ollamaProbe
            var lmStudio = await lmStudioProbe

            if force, ollama == .unreachable, lmStudio == .unreachable {
                try? await Task.sleep(for: retryDelay)
                async let ollamaRetry = Self.probeOllama(session: session, timeout: Self.retryTimeout)
                async let lmStudioRetry = Self.probeLMStudio(session: session, timeout: Self.retryTimeout)
                ollama = await ollamaRetry
                lmStudio = await lmStudioRetry
            }

            self?.complete(generation: myGeneration, outcomes: [ollama, lmStudio])
        }
        inFlight = task
        inFlightStarted = now()
        await task.value
    }

    /// Applies a finished probe. A superseded probe does nothing at all, so it
    /// can never overwrite the registry cache with an older model list.
    private func complete(generation finished: Int, outcomes: [LocalAIEndpointOutcome]) {
        guard finished == generation else { return }

        var found: [LocalAIDetection] = []
        for outcome in outcomes {
            guard case .detected(let detection) = outcome else { continue }
            registry.applyLocalModels(detection.models, for: detection.provider,
                                      reportedCount: detection.reportedCount)
            found.append(detection)
            logger.info("Detected \(detection.provider.rawValue, privacy: .public) with \(detection.models.count) chat models")
        }
        if found.isEmpty {
            logger.info("No local AI detected")
        }

        state = .finished(found)
        lastProbed = now()
        isProbing = false
        inFlight = nil
        inFlightStarted = nil
    }

    // MARK: Endpoints

    private struct OllamaTags: Decodable {
        struct Tag: Decodable {
            let name: String
            let remoteHost: String?
            let remoteModel: String?

            enum CodingKeys: String, CodingKey {
                case name
                case remoteHost = "remote_host"
                case remoteModel = "remote_model"
            }
        }
        let models: [Tag]
    }

    private struct LMStudioModels: Decodable {
        struct Model: Decodable { let id: String }
        let data: [Model]
    }

    /// GET http://localhost:11434/api/tags
    nonisolated static func probeOllama(session: URLSession,
                                        timeout: TimeInterval = requestTimeout) async -> LocalAIEndpointOutcome {
        guard let data = await fetch(ollamaTagsURL, session: session, timeout: timeout) else {
            return .unreachable
        }
        guard let body = data, let tags = try? JSONDecoder().decode(OllamaTags.self, from: body) else {
            return .notServing
        }
        // Remote entries run on ollama.com, not on this Mac.
        let isRemote: (OllamaTags.Tag) -> Bool = { $0.remoteHost != nil || $0.remoteModel != nil }
        let local = tags.models.filter { !isRemote($0) }.map(\.name)
        let chat = LocalModelFilter.filterChat(local)
        let onlyCloud = !tags.models.isEmpty && chat.isEmpty && tags.models.allSatisfy {
            isRemote($0) || $0.name.lowercased().contains("cloud")
        }
        return .detected(LocalAIDetection(provider: .ollama, models: chat,
                                          reportedCount: tags.models.count,
                                          onlyCloudModels: onlyCloud))
    }

    /// GET http://localhost:1234/v1/models
    nonisolated static func probeLMStudio(session: URLSession,
                                          timeout: TimeInterval = requestTimeout) async -> LocalAIEndpointOutcome {
        guard let data = await fetch(lmStudioModelsURL, session: session, timeout: timeout) else {
            return .unreachable
        }
        guard let body = data, let list = try? JSONDecoder().decode(LMStudioModels.self, from: body) else {
            return .notServing
        }
        let ids = list.data.map(\.id)
        return .detected(LocalAIDetection(provider: .lmStudio, models: LocalModelFilter.filterChat(ids),
                                          reportedCount: ids.count, onlyCloudModels: false))
    }

    /// nil on a transport failure; `.some(nil)` on a non-200 response;
    /// `.some(data)` on a 200.
    private nonisolated static func fetch(_ url: URL, session: URLSession,
                                          timeout: TimeInterval) async -> Data?? {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return .some(nil) }
            return .some(data)
        } catch {
            return nil
        }
    }
}
