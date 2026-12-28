import Foundation

struct DiscoveryBatch: Sendable {
    let jobs: [DiscoveredJob]
    var warning: String?
}

protocol JobSource: Sendable {
    var name: String { get }
    var isEnabled: Bool { get }
    var allowsPipelineRetry: Bool { get }
    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob]
    func discoverWithDiagnostics(config: DiscoveryConfig) async throws -> DiscoveryBatch
}

extension JobSource {
    var allowsPipelineRetry: Bool { true }

    func discoverWithDiagnostics(config: DiscoveryConfig) async throws -> DiscoveryBatch {
        DiscoveryBatch(jobs: try await discover(config: config))
    }
}

protocol CompanyBoardSource: JobSource {
    func slugs(in config: DiscoveryConfig) -> [String]
    func fetchBoard(slug: String, keywords: [String]) async throws -> [DiscoveredJob]
}

extension CompanyBoardSource {
    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        try await discoverWithDiagnostics(config: config).jobs
    }

    /// Companies move between platforms independently. Keep the results of
    /// working boards even if another company's listing has been retired.
    func discoverWithDiagnostics(config: DiscoveryConfig) async throws -> DiscoveryBatch {
        let boards = slugs(in: config)
        var jobs: [DiscoveredJob] = []
        var failures = 0
        var firstFailure: Error?
        let invalid = CharacterSet(charactersIn: "/?#%\\").union(.whitespacesAndNewlines).union(.controlCharacters)
        boardLoop: for (index, slug) in boards.enumerated() {
            try Task.checkCancellation()
            do {
                guard !slug.isEmpty, slug != ".", slug != "..",
                      slug.rangeOfCharacter(from: invalid) == nil
                else { throw URLError(.badURL) }
                jobs += try await fetchBoard(slug: slug, keywords: config.roleKeywords)
            } catch is CancellationError {
                throw CancellationError()
            } catch NetworkError.cancelled {
                throw NetworkError.cancelled
            } catch {
                try Task.checkCancellation()
                firstFailure = firstFailure ?? error
                // Do not keep calling the same host after an outage or rate limit.
                if let network = error as? NetworkError {
                    switch network {
                    case .transport, .rateLimited, .httpError(429), .httpError(500...599):
                        failures += boards.count - index
                        break boardLoop
                    default: break
                    }
                }
                failures += 1
            }
        }
        try Task.checkCancellation()
        if let firstFailure, failures == boards.count { throw firstFailure }
        let warning = failures > 0 ? "\(failures) of \(boards.count) boards unavailable" : nil
        return DiscoveryBatch(jobs: jobs, warning: warning)
    }
}
