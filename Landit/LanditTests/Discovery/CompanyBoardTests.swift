import Foundation
import Testing
@testable import Landit

/// Return fixtures for the real board URLs without opening a connection.
private final class BoardProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let parts = url.pathComponents
        if parts.contains("cancel") {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        if parts.contains("offline") {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotLoadFromNetwork))
            return
        }
        let payload: String
        if parts.contains("malformed") {
            payload = "{}"
        } else {
            switch url.host {
            case "api.lever.co": payload = #"[{"id":"a","text":"Swift Engineer"}]"#
            case "boards-api.greenhouse.io": payload = #"{"jobs":[{"id":2,"title":"Cloud Architect"}]}"#
            case "api.ashbyhq.com": payload = #"{"jobs":[{"id":"c","title":"Product Manager"}]}"#
            default: payload = "{}"
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: parts.contains("gone") ? 404 : 200,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct CompanyBoardTests {
    private func sources() -> [JobSource] {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BoardProtocol.self]
        let network = NetworkManager(session: URLSession(configuration: config))
        return [LeverSource(network: network), GreenhouseSource(network: network), AshbySource(network: network)]
    }

    private func config(_ boards: [String]) -> DiscoveryConfig {
        DiscoveryConfig(queries: [], locations: [], distanceMiles: 50, resultsPerQuery: 25,
                        remoteOnly: false, greenhouseSlugs: boards, leverSlugs: boards,
                        ashbySlugs: boards, customCareerPages: [], roleKeywords: [])
    }

    @Test func survivingBoardsPersistAndReportPartialCoverage() async throws {
        let db = try AppDatabase.makeEmpty()
        let store = ApplicationStore(database: db)
        let profile = try #require(try await ProfileStore(database: db).fetch())
        let pipeline = DiscoveryPipeline(sources: sources(), scorer: nil, store: store, profile: profile)
        let settings = config(["gone", "live", "malformed", "../invalid"])
        let run = await pipeline.run(config: settings)
        #expect(run.saved == 3)
        #expect(run.saveErrors == 0)
        #expect(run.sourceResults.count == 3)
        for result in run.sourceResults {
            #expect(result.status == .partial)
            #expect(result.errorMessage == "3 of 4 boards unavailable")
            let job = try #require(result.jobs.first)
            #expect(try await store.fetch(id: job.id)?.title == job.title)
        }
        let again = await pipeline.run(config: settings)
        #expect(again.saved == 0)
    }

    @Test func noBoardsIsEmptyAndAllMissingThrows() async throws {
        for source in sources() {
            #expect(try await source.discover(config: config([])).isEmpty)
            #expect(try await source.discoverWithDiagnostics(config: config(["live"])).warning == nil)
            do {
                _ = try await source.discover(config: config(["gone", "gone"]))
                Issue.record("A complete outage was reported as a successful search")
            } catch NetworkError.httpError(404) {}
        }
    }

    @Test func stopsOnNetworkOutageWithoutDroppingEarlierResults() async throws {
        for source in sources() {
            let batch = try await source.discoverWithDiagnostics(config: config(["live", "offline", "other"]))
            #expect(batch.jobs.count == 1)
            #expect(batch.warning == "2 of 3 boards unavailable")
        }
    }

    @Test func cancellationIsNeverPartialSuccess() async throws {
        for source in sources() {
            do {
                _ = try await source.discover(config: config(["live", "cancel", "live"]))
                Issue.record("Search continued after cancellation")
            } catch NetworkError.cancelled {}
        }
    }
}
