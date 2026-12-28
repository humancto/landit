import Foundation
import Testing
@testable import Landit

@Suite("Search continuity")
struct LaunchDiscoveryTests {
    @Test func activeStarterBoards() {
        let pack = CompanyStarterPack.resolveTopTech()
        #expect(pack.count == CompanyStarterPack.topTech.count)
        #expect(Set(pack.map(\.slug)).count == pack.count)
        #expect(pack.contains { $0.slug == "plaid" && $0.platform == .ashby })
        #expect(!CompanyDatabase.leverCompanies.contains { $0.slug == "plaid" })
        #expect(pack.contains { $0.slug == "palantir" && $0.platform == .lever })
    }

    @Test @MainActor func boardConsentAndRelaunch() throws {
        let suite = "Landit.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SourcesConfigViewModel(defaults: defaults)
        model.loadStarterPack()
        let restored = SourcesConfigViewModel(defaults: defaults)
        try #require(!restored.ashbySlugs.isEmpty)
        #expect(restored.buildConfig().ashbySlugs == model.ashbySlugs)
        #expect(CompanyBoardPreferences.load(from: defaults, scheduled: true) == nil)
        restored.scheduleSelectedBoards = true
        let reopened = SourcesConfigViewModel(defaults: defaults)
        #expect(reopened.scheduleSelectedBoards)
        #expect(CompanyBoardPreferences.load(from: defaults, scheduled: true)?["ashby"] == model.ashbySlugs)
        reopened.selectedCompanies.removeLast()
        #expect(CompanyBoardPreferences.load(from: defaults, scheduled: true) == nil)
        reopened.selectedCompanies = []
        #expect(CompanyBoardPreferences.load(from: defaults, scheduled: false)?.isEmpty == true)
    }

    @Test func browserSearchKeepsRoleAndCity() throws {
        let url = try #require(IndeedSource.browserURL(for: config))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.host == "www.indeed.com")
        #expect(url.absoluteString.contains("C%2B%2B"))
        #expect(items.first { $0.name == "q" }?.value == "C++ & iOS")
        #expect(items.first { $0.name == "l" }?.value == "Austin, TX")
    }

    @Test func blockedSearchPreservesEarlierResults() async throws {
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [IndeedFixture.self]
        let source = IndeedSource(session: URLSession(configuration: settings))
        #expect(!source.allowsPipelineRetry)
        var search = config
        search.queries = ["fixture", "denied"]
        let batch = try await source.discoverWithDiagnostics(config: search)
        #expect(batch.warning != nil && batch.jobs.count == 1)
        search.queries = ["denied"]
        await #expect(throws: NSError.self) { _ = try await source.discover(config: search) }
    }

    private var config: DiscoveryConfig {
        DiscoveryConfig(queries: ["C++ & iOS"], locations: ["Remote", "Austin, TX"], distanceMiles: 50,
                        resultsPerQuery: 20, remoteOnly: false, greenhouseSlugs: [], leverSlugs: [],
                        ashbySlugs: [], customCareerPages: [], roleKeywords: [])
    }
}

private final class IndeedFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let code = url.query?.contains("q=fixture") == true ? 200 : 403
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"<div data-jk="abc123"><span id="jobTitle1">Engineer</span></div>"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
