import Foundation
import Testing
@testable import Landit

// MARK: - Critical-flow smoke tests (KIN-31)
//
// These drive the ViewModels and stores a new user hits on day one, end to
// end, against a throwaway in-memory database (`AppDatabase.makeEmpty()`).
// Rules for anything added here:
//   - never touch `AppDatabase.shared`, `RecordingStore.shared`, the Keychain,
//     or the network; AI clients are stubbed
//   - deterministic: no sleeps, no wall-clock assertions, fixed fixtures
//   - fast: the whole suite must stay well under 10 seconds
//
// CI runs this suite on its own with `--filter SmokeFlowTests`.

@Suite("Smoke: critical flows")
struct SmokeFlowTests {

    // MARK: Flow 1 — onboarding state machine → profile saved

    @MainActor
    @Test func onboardingWalksEveryStepAndSavesProfile() async throws {
        let db = try AppDatabase.makeEmpty()
        let vm = OnboardingViewModel()

        // State machine: starts at welcome, back is a no-op at the start.
        #expect(vm.step == .welcome)
        vm.goBack()
        #expect(vm.step == .welcome)

        // Walk forward through every step in order.
        var visited: [OnboardingStep] = [vm.step]
        for _ in 1..<OnboardingStep.allCases.count {
            vm.advance()
            visited.append(vm.step)
        }
        #expect(visited == OnboardingStep.allCases)

        // Advance is a no-op past the last step; back works from the end.
        vm.advance()
        #expect(vm.step == .firstInterview)
        vm.goBack()
        #expect(vm.step == .notifications)

        // Profile validation gates on first name only.
        #expect(!vm.profileIsValid)
        vm.firstName = "   "
        #expect(!vm.profileIsValid)
        vm.firstName = "  Ada "
        vm.lastName = " Lovelace"
        vm.email = "ada@example.com "
        vm.location = " London"
        vm.targetRoles = "iOS Engineer, , Staff Engineer ,"
        #expect(vm.profileIsValid)

        // No API keys entered: finish() must not imply a Keychain write.
        #expect(!vm.hasAtLeastOneKey)

        // Use the same completion action as the last onboarding screen.
        // Inject a temporary store and opt out of seeding user defaults.
        vm.makeDatabase = { db }
        vm.seedSampleData = false
        vm.advance()
        #expect(vm.step == .firstInterview)
        try #require(await vm.commitFinish(.skip))
        #expect(!vm.isSaving)
        #expect(vm.apiKeys.isEmpty)
        let store = ProfileStore(database: db)
        let saved = try #require(try await store.fetch())
        #expect(saved.fullName == "Ada Lovelace")
        #expect(saved.email == "ada@example.com")
        #expect(saved.location == "London")
        #expect(saved.targetRoles.value == ["iOS Engineer", "Staff Engineer"])
    }

    // MARK: Flow 2 — application created and moved through statuses

    @Test func applicationMovesThroughPipeline() async throws {
        let db = try AppDatabase.makeEmpty()
        let store = ApplicationStore(database: db)

        // Minimal fixture: a couple of unrelated rows so the counts below
        // prove the status filter, not just "one row exists".
        try await store.save(Application.new(id: "smoke-fixture-1", title: "Data Engineer", company: "Initech", platform: "smoke"))
        try await store.save(Application.new(id: "smoke-fixture-2", title: "Designer", company: "Globex", platform: "smoke"))

        let app = Application.new(id: "smoke-app", title: "iOS Engineer", company: "Acme", platform: "smoke")
        try await store.save(app)

        let created = try #require(try await store.fetch(id: "smoke-app"))
        #expect(created.status == ApplicationStatus.discovered.rawValue)
        #expect(try await store.count(status: .discovered) == 3)

        // Happy path through the pipeline.
        let path: [ApplicationStatus] = [.matched, .applied, .interviewing, .offer]
        for status in path {
            try await store.updateStatus(id: "smoke-app", status: status)
            let current = try #require(try await store.fetch(id: "smoke-app"))
            #expect(current.status == status.rawValue)
            if status == .applied {
                #expect(current.appliedAt != nil)
                #expect(current.followUpDate != nil, "applying auto-schedules a follow-up")
            }
        }

        #expect(try await store.count(status: .offer) == 1)
        #expect(try await store.count(status: .discovered) == 2)
        let offers = try await store.fetchAll(status: .offer)
        #expect(offers.map(\.id) == ["smoke-app"])

        // An illegal jump is rejected and leaves the row untouched.
        await #expect(throws: ApplicationStoreError.self) {
            try await store.updateStatus(id: "smoke-app", status: .discovered)
        }
        #expect(try await store.fetch(id: "smoke-app")?.status == ApplicationStatus.offer.rawValue)
    }

    // MARK: Flow 3 — text interview created, scored, persisted, read back

    @Test func textInterviewIsScoredPersistedAndListedInHistory() async throws {
        let db = try AppDatabase.makeEmpty()

        let config = InterviewConfig(
            type: .behavioral,
            difficulty: .mid,
            language: .english,
            jobDescription: "Build delightful macOS apps.",
            resumeContext: "Five years of Swift.",
            mode: .text
        )
        let transcript = [
            TranscriptEntry(role: "model", text: "Tell me about a hard bug you fixed.", timestamp: 0),
            TranscriptEntry(role: "user", text: "A deadlock reading a child process pipe.", timestamp: 1),
        ]
        let profile = try #require(try await ProfileStore(database: db).fetch())

        let scorer = FeedbackGenerator(aiClient: SmokeStubAIClient(response: SmokeStubAIClient.feedbackJSON), modelID: "test-model")
        var session = try await scorer.generate(transcript: transcript, config: config, profile: profile)
        session.durationSeconds = 600

        // The score should match the structured response.
        #expect(session.overallScore == 82)
        #expect(session.interviewType == InterviewType.behavioral.rawValue)
        #expect(session.summary == "Clear, structured answers.")

        let sessions = SessionStore(database: db)
        try await sessions.save(session)

        // History reads through `SessionStore.fetchAll`.
        let history = try await sessions.fetchAll()
        #expect(history.count == 1)
        let stored = try #require(history.first)
        #expect(stored.id == session.id)
        #expect(stored.aiProvider == AIProvider.anthropic.rawValue)
        #expect(stored.aiModel == "test-model")
        #expect(stored.overallScore == 82)
        #expect(stored.durationSeconds == 600)
        #expect(stored.transcript.contains("deadlock"))

        let byId = try #require(try await sessions.fetch(id: session.id))
        #expect(byId.summary == "Clear, structured answers.")
        #expect(try await sessions.fetchByType(.behavioral).count == 1)
    }
}

// MARK: - Stub AI client (no network)

private struct SmokeStubAIClient: AIClientProtocol {
    let provider: AIProvider = .anthropic
    let response: String

    static let feedbackJSON = """
    {"overall_score":82,
     "categories":[{"name":"Technical","score":80,"feedback":"Solid."},
                   {"name":"Communication","score":85,"feedback":"Clear."}],
     "strengths":["Concrete examples"],
     "weaknesses":["Quantify impact"],
     "suggested_answers":[{"question":"Hard bug?","user_answer":"Deadlock.","better_answer":"Deadlock, with metrics."}],
     "summary":"Clear, structured answers."}
    """

    func complete(prompt: String, systemPrompt: String?, model: String?, timeout: TimeInterval) async throws -> String {
        response
    }

    func completeJSON<T: Decodable & Sendable>(prompt: String, systemPrompt: String?, model: String?, type: T.Type) async throws -> T {
        try JSONDecoder().decode(T.self, from: Data(response.utf8))
    }

    func stream(prompt: String, systemPrompt: String?, model: String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(response)
            continuation.finish()
        }
    }
}
