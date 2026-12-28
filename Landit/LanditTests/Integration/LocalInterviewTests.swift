import Foundation
import Testing
@testable import Landit

/// Explicit opt-in only. Uses an existing local model with a synthetic profile.
/// No model download, cloud fallback, saved credentials or production database.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["LANDIT_TEST_OLLAMA_MODEL"] != nil))
func localInterviewThroughHistoryAndExport() async throws {
    let model = try #require(ProcessInfo.processInfo.environment["LANDIT_TEST_OLLAMA_MODEL"])
    let db = try AppDatabase.makeEmpty()
    let onboarding = OnboardingViewModel()
    onboarding.makeDatabase = { db }
    onboarding.seedSampleData = false
    onboarding.firstName = "Avery"
    onboarding.targetRoles = "Mac Engineer"
    try #require(await onboarding.commitFinish(.skip))

    let client = OllamaClient()
    try #require(await OllamaClient.isAvailable())
    try #require(await OllamaClient.listModels().contains(model))
    let vm = MockInterviewViewModel()
    vm.makeDatabase = { db }
    vm.start(config: InterviewConfig(type: .behavioral, difficulty: .mid, language: .english,
                                     jobDescription: "Maintain a Mac app.", resumeContext: "Five years of Swift.", mode: .text)) { (client, model) }
    #expect(vm.messages.count == 1)
    vm.inputText = "I led a Swift migration. I fixed a deadlock by draining pipes before waiting for child processes. Support tickets fell by 40 percent."
    await vm.sendMessage()
    try #require(vm.messages.count == 3)
    let reply = try #require(vm.messages.last)
    #expect(reply.role == "assistant")
    #expect(!reply.text.isEmpty && !reply.text.contains("trouble generating"))
    await vm.endInterview()
    try #require(vm.feedbackGenerated)
    let session = try #require(vm.sessionResult)
    #expect(!session.categoryScores.contains(FeedbackGenerator.fallbackFeedbackMarker))
    #expect((0...100).contains(session.overallScore))
    #expect(!session.summary.isEmpty)
    let exported = try await DataExporter(db: db).exportJSON()
    let copy = try AppDatabase.makeEmpty()
    #expect(try await DataExporter(db: copy).importJSON(exported) == 1)
    let row = try #require(try await SessionStore(database: copy).fetch(id: session.id))
    #expect(row.aiProvider == client.provider.rawValue)
    #expect(row.aiModel == model)
    #expect(row.transcript == session.transcript)
    #expect(row.overallScore == session.overallScore)
    print("Local interview persisted \(vm.messages.count) messages and a score of \(row.overallScore) using \(row.aiProvider)")
}

@MainActor
@Test func failedInterviewScoringCanRetryWithoutSavingInventedScores() async throws {
    let db = try AppDatabase.makeEmpty()
    let client = ScriptedAIClient(provider: .ollama, [
        .reply("What was the outcome?"),
        .reply("} broken {"),
        .reply(ScriptedAIClient.feedbackJSON(105)),
        .reply(ScriptedAIClient.feedbackJSON(76))
    ])
    let vm = MockInterviewViewModel()
    vm.makeDatabase = { db }
    vm.start(config: InterviewConfig(type: .behavioral, difficulty: .mid, language: .english,
                                     jobDescription: "", resumeContext: "", mode: .text)) { (client, "fixture") }
    vm.inputText = "I reduced launch time by 30 percent."
    await vm.sendMessage()
    let store = SessionStore(database: db)
    for _ in 0..<2 {
        await vm.endInterview()
        #expect(vm.sessionResult == nil)
        #expect(!vm.feedbackGenerated && !vm.isGeneratingFeedback)
        #expect(vm.messages.count == 3)
        #expect(try await store.fetchAll().isEmpty)
    }
    await vm.endInterview()
    await vm.endInterview()
    #expect(vm.feedbackGenerated)
    let history = try await store.fetchAll()
    #expect(history.map(\.overallScore) == [76])
    #expect(history.first?.aiProvider == "ollama")
    #expect(history.first?.aiModel == "fixture")
    #expect(client.callCount == 4)
}
