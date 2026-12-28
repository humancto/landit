import Foundation
import GRDB
import Testing
@testable import Landit

// Onboarding warm-up interview (KIN-19). No network: every AI call goes to
// `ScriptedAIClient`; every database is `AppDatabase.makeEmpty()`.

@MainActor
@Suite("Onboarding: first interview view model")
struct FirstInterviewViewModelTests {

    // MARK: Fixtures

    private static let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeVM(
        _ client: AIClientProtocol?,
        role: String = "iOS Engineer",
        database: AppDatabase? = nil,
        resolverCalls: Counter = Counter()
    ) throws -> (FirstInterviewViewModel, AppDatabase) {
        let db = try database ?? AppDatabase.makeEmpty()
        let resolved = client.map { FirstInterviewViewModel.ResolvedClient(client: $0, modelID: "test-model") }
        let vm = FirstInterviewViewModel(
            role: role, firstName: "Ada", lastName: "Lovelace",
            database: db,
            resolver: {
                resolverCalls.value += 1
                return resolved
            },
            clock: { Self.fixedDate }
        )
        return (vm, db)
    }

    @MainActor final class Counter { var value = 0 }

    private func answer(_ vm: FirstInterviewViewModel, _ text: String) async {
        vm.inputText = text
        await vm.submitAnswer()
    }

    private func sessionCount(_ db: AppDatabase) async throws -> Int {
        try await SessionStore(database: db).count()
    }

    private func signalCount(_ db: AppDatabase) async throws -> Int {
        try await db.dbWriter.read { try AnonymousSignal.fetchCount($0) }
    }

    // MARK: 1. Happy path

    @Test func happyPathScoresAndSavesOnlyOnFinish() async throws {
        let stub = ScriptedAIClient([
            .reply("What was the hardest trade-off you made?"),
            .reply("How do you handle conflict on a team?"),
            .reply(ScriptedAIClient.feedbackJSON(82)),
        ])
        let (vm, db) = try makeVM(stub)

        #expect(vm.phase == .intro)
        await vm.run()
        #expect(vm.phase == .asking(0))
        #expect(vm.questions.first?.contains("iOS Engineer") == true)

        await answer(vm, "Built the offline sync engine.")
        #expect(vm.phase == .asking(1))
        #expect(vm.questions[1] == "What was the hardest trade-off you made?")
        await answer(vm, "Consistency over latency.")
        #expect(vm.phase == .asking(2))
        await answer(vm, "Talk it out, then write it down.")
        #expect(vm.phase == .scored)

        let session = try #require(vm.scoredSession)
        #expect(session.overallScore == 82)
        #expect(session.aiProvider == stub.provider.rawValue)
        #expect(session.aiModel == "test-model")
        #expect(session.templateId == FirstInterviewViewModel.templateId)
        #expect(session.mode == "text")
        #expect(session.interviewType == "behavioral")
        #expect(session.applicationId == nil)

        // The transcript has exactly three Q/A pairs.
        let transcript = try JSONDecoder().decode([TranscriptEntry].self, from: Data(session.transcript.utf8))
        #expect(transcript.map(\.role) == ["model", "user", "model", "user", "model", "user"])

        // Nothing is written until onboarding finishes.
        #expect(try await sessionCount(db) == 0)
        try await vm.save(to: SessionStore(database: db), saveInterview: true)
        #expect(try await sessionCount(db) == 1)
        #expect(try await SessionStore(database: db).fetchAll().first?.overallScore == 82)
        #expect(try await signalCount(db) == 0)
    }

    // MARK: 2. Unavailable

    @Test func noProviderShowsUnavailableAndWritesNothing() async throws {
        let (vm, db) = try makeVM(nil)
        await vm.run()
        #expect(vm.phase == .unavailable(.noProvider))

        vm.inputText = "hello there"
        await vm.submitAnswer()
        #expect(vm.phase == .unavailable(.noProvider))
        #expect(vm.answers.isEmpty)

        try await vm.save(to: SessionStore(database: db), saveInterview: true)
        #expect(try await sessionCount(db) == 0)
    }

    // MARK: 3. start() is idempotent mid-interview

    @Test func startIsIgnoredMidInterviewAndWhenScored() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .reply(ScriptedAIClient.feedbackJSON(75)),
        ])
        let calls = Counter()
        let (vm, _) = try makeVM(stub, resolverCalls: calls)
        await vm.run()
        await answer(vm, "First answer")
        #expect(vm.phase == .asking(1))

        await vm.run()
        #expect(vm.phase == .asking(1))
        #expect(vm.answers.count == 1)
        #expect(calls.value == 1)

        await answer(vm, "Second answer")
        await answer(vm, "Third answer")
        #expect(vm.phase == .scored)
        await vm.run()
        #expect(vm.phase == .scored)
        #expect(calls.value == 1)
    }

    // MARK: 4. Skip during scoring drops a late result

    @Test func skipDuringScoringDropsLateResult() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .suspend(id: 1),
        ])
        let (vm, db) = try makeVM(stub)
        await vm.run()
        await answer(vm, "a1")
        await answer(vm, "a2")

        vm.inputText = "a3"
        vm.submit()
        #expect(vm.phase == .scoring)
        await stub.waitForCalls(3)
        vm.cancel()
        vm.discard()
        stub.resume(id: 1, reply: ScriptedAIClient.feedbackJSON(90))
        await vm.waitForPendingWork()

        #expect(vm.phase != .scored)
        #expect(vm.scoredSession == nil)
        #expect(vm.sessionToSave(saveInterview: true) == nil)
        try await vm.save(to: SessionStore(database: db), saveInterview: true)
        #expect(try await sessionCount(db) == 0)
    }

    // MARK: 5. Skip during thinking

    @Test func skipDuringThinkingDropsLateQuestion() async throws {
        let stub = ScriptedAIClient([.suspend(id: 1)])
        let (vm, db) = try makeVM(stub)
        await vm.run()
        vm.inputText = "a1"
        vm.submit()
        #expect(vm.phase == .thinking(0))
        await stub.waitForCalls(1)
        vm.cancel()
        vm.discard()
        stub.resume(id: 1, reply: "What is your favourite design pattern?")
        await vm.waitForPendingWork()

        #expect(vm.questions.count == 1)
        #expect(vm.discarded)
        try await vm.save(to: SessionStore(database: db), saveInterview: true)
        #expect(try await sessionCount(db) == 0)
    }

    // MARK: 6. Back-cancel restores the answer

    @Test func cancelDuringThinkingRestoresAnswer() async throws {
        let stub = ScriptedAIClient([.suspend(id: 1), .suspend(id: 2)])
        let (vm, _) = try makeVM(stub)
        await vm.run()
        vm.inputText = "My first answer"
        vm.submit()
        await stub.waitForCalls(1)

        vm.cancel()
        #expect(vm.phase == .asking(0))
        #expect(vm.inputText == "My first answer")
        #expect(vm.answers.isEmpty)

        stub.resume(id: 1, reply: "A late question that should be dropped?")
        await vm.waitForPendingWork()
        #expect(vm.phase == .asking(0))
        #expect(vm.questions.count == 1)

        vm.submit()
        #expect(vm.answers.count == 1)
        #expect(vm.phase == .thinking(0))
        await stub.waitForCalls(2)
        stub.resume(id: 2, reply: "What happened next in that project?")
        await vm.waitForPendingWork()
        #expect(vm.phase == .asking(1))
        #expect(vm.questions == [vm.questions[0], "What happened next in that project?"])
    }

    // MARK: 7. Follow-up failure falls back

    @Test func followUpFailureUsesFallbackQuestion() async throws {
        let stub = ScriptedAIClient([.fail(URLError(.timedOut)), .reply("no question here")])
        let (vm, _) = try makeVM(stub)
        await vm.run()
        await answer(vm, "a1")
        #expect(vm.phase == .asking(1))
        #expect(vm.questions[1] == FirstInterviewViewModel.fallbackQuestions[0])
        await answer(vm, "a2")
        #expect(vm.phase == .asking(2))
        #expect(vm.questions[2] == FirstInterviewViewModel.fallbackQuestions[1])
    }

    // MARK: 8. Scoring failure + retry

    @Test func scoringFailureThenRetrySucceeds() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .fail(AIClientError.serverError(500, "boom")),
            .reply(ScriptedAIClient.feedbackJSON(71)),
        ])
        let (vm, db) = try makeVM(stub)
        await vm.run()
        await answer(vm, "a1")
        await answer(vm, "a2")
        await answer(vm, "a3")
        #expect(vm.phase == .failed(FirstInterviewViewModel.scoringFailedMessage))
        #expect(vm.scoredSession == nil)
        try await vm.save(to: SessionStore(database: db), saveInterview: true)
        #expect(try await sessionCount(db) == 0)

        vm.retry()
        await vm.waitForPendingWork()
        #expect(vm.phase == .scored)
        #expect(vm.scoredSession?.overallScore == 71)
        #expect(vm.answers.count == 3)
    }

    // MARK: 9. Malformed feedback preserves answers for a retry

    @Test func malformedScoreIsNotSaved() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .reply("Sorry, I can't produce JSON today."),
        ])
        let (vm, db) = try makeVM(stub)
        await vm.run()
        await answer(vm, "a1")
        await answer(vm, "a2")
        await answer(vm, "a3")
        #expect(vm.phase == .failed(FirstInterviewViewModel.scoringFailedMessage))
        #expect(vm.answers.count == 3)
        #expect(vm.scoredSession == nil)
        #expect(vm.sessionToSave(saveInterview: true) == nil)
        try await vm.save(to: SessionStore(database: db), saveInterview: true)
        #expect(try await sessionCount(db) == 0)
    }

    // MARK: 10. saveInterview: false never writes

    @Test func saveInterviewFalseNeverWrites() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .reply(ScriptedAIClient.feedbackJSON(88)),
        ])
        let (vm, db) = try makeVM(stub)
        await vm.run()
        await answer(vm, "a1")
        await answer(vm, "a2")
        await answer(vm, "a3")
        #expect(vm.phase == .scored)
        #expect(vm.sessionToSave(saveInterview: false) == nil)
        try await vm.save(to: SessionStore(database: db), saveInterview: false)
        #expect(try await sessionCount(db) == 0)
    }

    // MARK: 11. Blank answer ignored

    @Test func blankAnswerIsIgnored() async throws {
        let stub = ScriptedAIClient()
        let (vm, _) = try makeVM(stub)
        await vm.run()
        vm.inputText = "   \n  "
        #expect(!vm.canSubmit)
        await vm.submitAnswer()
        #expect(vm.phase == .asking(0))
        #expect(vm.answers.isEmpty)
        #expect(stub.callCount == 0)
    }

    // MARK: 12. Answer cap

    @Test func answerIsCappedAt2000Characters() async throws {
        let (vm, _) = try makeVM(ScriptedAIClient())
        vm.inputText = String(repeating: "a", count: 2500)
        #expect(vm.inputText.count == 2000)
        #expect(vm.answerWasTrimmed)

        vm.inputText = String(repeating: "b", count: 1999)
        #expect(vm.inputText.count == 1999)
    }

    // MARK: 13. sanitizeQuestion

    @Test func sanitizeQuestionTable() {
        let s = FirstInterviewViewModel.sanitizeQuestion
        #expect(s("<think>Let me think.\nOK?</think>\nWhat drives you?") == "What drives you?")
        #expect(s("Sure! Here's a question:\n**Q2:** How do you handle conflict?") == "How do you handle conflict?")
        #expect(s("Question 3: What would your manager say about you?") == "What would your manager say about you?")
        #expect(s("Thanks for sharing. What did you learn from it?") == "What did you learn from it?")
        #expect(s("<think>What is my question going to be?") == nil)
        #expect(s("Tell me more about that project.") == nil)
        #expect(s(String(repeating: "x", count: 399) + "?") == nil)
        #expect(s("Why?") == nil)
    }

    // MARK: 19. Double submit / double start in one tick

    @Test func doubleSubmitIsOneAnswerAndOneCall() async throws {
        let stub = ScriptedAIClient([.suspend(id: 1)])
        let (vm, _) = try makeVM(stub)
        await vm.run()

        vm.inputText = "a"
        vm.submit()
        vm.submit()
        #expect(vm.answers.count == 1)
        #expect(vm.phase == .thinking(0))
        await stub.waitForCalls(1)
        #expect(stub.callCount == 1)

        stub.resume(id: 1, reply: "What happened after you shipped it?")
        await vm.waitForPendingWork()
        #expect(vm.phase == .asking(1))
        #expect(stub.callCount == 1)
    }

    @Test func doubleStartResolvesOnce() async throws {
        let calls = Counter()
        let (vm, _) = try makeVM(ScriptedAIClient(), resolverCalls: calls)
        vm.start()
        vm.start()
        await vm.waitForPendingWork()
        #expect(calls.value == 1)
        #expect(vm.phase == .asking(0))

        let noProviderCalls = Counter()
        let (unavailable, _) = try makeVM(nil, resolverCalls: noProviderCalls)
        await unavailable.run()
        #expect(unavailable.phase == .unavailable(.noProvider))
        unavailable.start()
        unavailable.start()
        await unavailable.waitForPendingWork()
        #expect(noProviderCalls.value == 2)
        #expect(unavailable.phase == .unavailable(.noProvider))
    }

    // MARK: 20. Cancel from scoring pops the third answer

    @Test func cancelFromScoringPopsAnswer() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .suspend(id: 1),
            .reply(ScriptedAIClient.feedbackJSON(70)),
        ])
        let (vm, _) = try makeVM(stub)
        await vm.run()
        await answer(vm, "a1")
        await answer(vm, "a2")
        vm.inputText = "a3 draft"
        vm.submit()
        await stub.waitForCalls(3)

        vm.cancel()
        #expect(vm.phase == .asking(2))
        #expect(vm.answers.count == 2)
        #expect(vm.inputText == "a3 draft")

        stub.resume(id: 1, reply: ScriptedAIClient.feedbackJSON(99))
        await vm.waitForPendingWork()
        #expect(vm.phase == .asking(2))

        await vm.submitAnswer()
        #expect(vm.phase == .scored)
        #expect(vm.scoredSession?.overallScore == 70)
        let transcript = try JSONDecoder().decode(
            [TranscriptEntry].self, from: Data(try #require(vm.scoredSession).transcript.utf8))
        #expect(transcript.count == 6)
    }

    // MARK: 21. Thinking-model feedback

    @Test func thinkingModelFeedbackParses() async throws {
        let feedback = "<think>{\"x\": 1} reasoning {}</think>" + ScriptedAIClient.feedbackJSON(77)
        let stub = ScriptedAIClient(provider: .ollama, [
            .reply("<think>hmm</think>What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .reply(feedback),
        ])
        let wrapped = ThinkStrippingClient(inner: stub, noThink: true)
        let (vm, db) = try makeVM(wrapped)
        await vm.run()
        await answer(vm, "a1")
        #expect(vm.questions[1] == "What did you learn from that project?")
        await answer(vm, "a2")
        await answer(vm, "a3")

        #expect(vm.phase == .scored)
        let session = try #require(vm.scoredSession)
        #expect(session.overallScore == 77)
        #expect(session.aiProvider == AIProvider.ollama.rawValue)
        #expect(ScorecardCardModel.isShareable(session))
        #expect(stub.prompts.last?.hasSuffix("/no_think") == true)
        try await vm.save(to: SessionStore(database: db), saveInterview: true)
        #expect(try await sessionCount(db) == 1)
    }

    @Test func noThinkOffLeavesPromptAlone() async throws {
        let stub = ScriptedAIClient(provider: .ollama, [.reply("What did you learn from that project?")])
        let (vm, _) = try makeVM(ThinkStrippingClient(inner: stub, noThink: false))
        await vm.run()
        await answer(vm, "a1")
        #expect(stub.prompts.last?.hasSuffix("/no_think") == false)
    }

    // MARK: 22. Invalid typed key

    @Test func rejectedKeyRestoresAnswerAndExplains() async throws {
        let stub = ScriptedAIClient(provider: .groq, [.fail(AIClientError.serverError(401, "invalid key"))])
        let (vm, _) = try makeVM(stub)
        await vm.run()
        await answer(vm, "My answer")
        #expect(vm.phase == .unavailable(.keyRejected(providerName: AIProvider.groq.displayName)))
        #expect(vm.answers.isEmpty)
        #expect(vm.inputText == "My answer")
    }

    @Test func serverErrorFallsBackInsteadOfRejectingKey() async throws {
        let stub = ScriptedAIClient(provider: .groq, [.fail(AIClientError.serverError(500, "down"))])
        let (vm, _) = try makeVM(stub)
        await vm.run()
        await answer(vm, "My answer")
        #expect(vm.phase == .asking(1))
        #expect(vm.questions[1] == FirstInterviewViewModel.fallbackQuestions[0])
    }

    @Test func authErrorClassification() {
        #expect(FirstInterviewViewModel.isAuthError(AIClientError.serverError(403, "")))
        #expect(FirstInterviewViewModel.isAuthError(AIClientError.noAPIKey(.openai)))
        #expect(FirstInterviewViewModel.isAuthError(AIClientError.serverError(400, "API key not valid. Please pass a valid API key.")))
        #expect(!FirstInterviewViewModel.isAuthError(AIClientError.serverError(400, "bad request")))
        #expect(!FirstInterviewViewModel.isAuthError(AIClientError.rateLimited))
        #expect(!FirstInterviewViewModel.isAuthError(URLError(.notConnectedToInternet)))
    }

    // MARK: Scoring copy

    @Test func scoringElapsedCopy() async throws {
        let stub = ScriptedAIClient([
            .reply("What did you learn from that project?"),
            .reply("What would you do differently next time?"),
            .suspend(id: 1),
        ])
        let (vm, _) = try makeVM(stub)
        await vm.run()
        await answer(vm, "a1")
        await answer(vm, "a2")
        vm.inputText = "a3"
        vm.submit()
        let start = Self.fixedDate
        #expect(vm.scoringElapsedText(now: start.addingTimeInterval(42)) == "Scoring your answers… 0:42")
        #expect(vm.scoringSlowHint(now: start.addingTimeInterval(10)) == nil)
        #expect(vm.scoringSlowHint(now: start.addingTimeInterval(31)) != nil)
        await stub.waitForCalls(3)
        vm.cancel()
        stub.resume(id: 1, reply: "x")
        await vm.waitForPendingWork()
    }

    @Test func emptyRoleUsesGenericQuestionAndNoJobContext() {
        #expect(!FirstInterviewViewModel.firstQuestion(role: " ").contains(" as a "))
        #expect(FirstInterviewViewModel.interviewConfig(role: "").jobDescription.isEmpty)
        #expect(FirstInterviewViewModel.interviewConfig(role: "PM").jobDescription == "Target role: PM")
    }
}
