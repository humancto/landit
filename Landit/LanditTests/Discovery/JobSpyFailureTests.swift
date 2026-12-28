import Foundation
import Testing
@testable import Landit

private func jobSpyFixtureConfig(queries: [String] = ["fixture-role"]) -> DiscoveryConfig {
    DiscoveryConfig(
        queries: queries,
        locations: ["Los Angeles, CA"],
        distanceMiles: 50,
        resultsPerQuery: 5,
        remoteOnly: false,
        greenhouseSlugs: [],
        leverSlugs: [],
        ashbySlugs: [],
        customCareerPages: [],
        roleKeywords: []
    )
}

@Test func jobSpyRuntimeFailureIsReportedInsteadOfEmptySuccess() async {
    let source = JobSpySource(
        pythonPath: #filePath,
        scriptPath: #filePath,
        processExecutor: { _, _, _ in
            throw JobSpyError.processFailed("fixture scraper crashed")
        }
    )

    do {
        _ = try await source.discover(config: jobSpyFixtureConfig())
        Issue.record("JobSpy unexpectedly converted a process failure into an empty success")
    } catch {
        #expect(error.localizedDescription.contains("fixture scraper crashed"))
        #expect(error.localizedDescription.contains("partially failed"))
    }
}

@Test func jobSpyInvalidOutputIsReportedAsActionableFailure() async {
    let source = JobSpySource(
        pythonPath: #filePath,
        scriptPath: #filePath,
        processExecutor: { _, _, _ in
            Data("not-json".utf8)
        }
    )

    do {
        _ = try await source.discover(config: jobSpyFixtureConfig(queries: ["fixture-invalid-output"]))
        Issue.record("JobSpy unexpectedly accepted invalid output")
    } catch {
        #expect(error.localizedDescription.contains("invalid JSON"))
        #expect(error.localizedDescription.contains("partially failed"))
    }
}

@Test func jobSpyValidEmptyResponseRemainsAVisibleEmptySource() async throws {
    let source = JobSpySource(
        pythonPath: #filePath,
        scriptPath: #filePath,
        processExecutor: { _, _, _ in
            Data(#"{"jobs":[]}"#.utf8)
        }
    )

    let jobs = try await source.discover(config: jobSpyFixtureConfig(queries: ["fixture-empty-response"]))
    #expect(jobs.isEmpty)
}

@Test func jobSpyDoesNotEchoSearchesOrSubprocessDataInFailures() async throws {
    let marker = UUID().uuidString
    let query = "private-role-\(UUID().uuidString)"
    let response = try JSONSerialization.data(withJSONObject: ["error": marker])
    let source = JobSpySource(pythonPath: #filePath, scriptPath: #filePath,
                              processExecutor: { _, _, _ in response })
    do {
        _ = try await source.discover(config: jobSpyFixtureConfig(queries: [query]))
        Issue.record("Expected a local scraper error")
    } catch {
        let message = error.localizedDescription
        #expect(message.contains("rejected the search request"))
        #expect(!message.contains(query))
        #expect(!message.contains("Los Angeles"))
        #expect(!message.contains(marker))
    }
}
