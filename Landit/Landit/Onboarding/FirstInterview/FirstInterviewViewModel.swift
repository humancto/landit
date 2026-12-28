import Foundation
import Observation

/// The three-question text interview at the end of onboarding (KIN-19).
///
/// Reuses the text mock interview's interviewer prompt and `FeedbackGenerator`.
/// The scored session stays in memory; `OnboardingViewModel.finish(saveInterview:)`
/// saves it after the sample-data seeder has run, so the seeder still sees an
/// empty `interviewSessions` table.
///
/// Ownership rule: every guard, answer mutation and phase change that starts
/// an operation happens synchronously in the entry point, before the `Task`
/// is created. Async bodies mutate state only while their run id is current.
/// Whoever bumps `runID` owns the phase.
@MainActor @Observable
final class FirstInterviewViewModel {

    enum UnavailableReason: Equatable {
        case noProvider
        case keyRejected(providerName: String)
    }

    enum Phase: Equatable {
        case intro
        case resolving
        case unavailable(UnavailableReason)
        case asking(Int)
        case thinking(Int)
        case scoring
        case scored
        case failed(String)
    }

    struct ResolvedClient: Sendable {
        let client: AIClientProtocol
        let modelID: String
    }

    // MARK: Constants

    nonisolated static let questionCount = 3
    nonisolated static let templateId = "onboarding-first-interview"
    nonisolated static let maxAnswerLength = 2000
    nonisolated static let followUpTimeout: TimeInterval = 20
    nonisolated static let slowScoringThreshold: TimeInterval = 30

    /// Used for Q2 / Q3 when the follow-up call fails, times out or returns
    /// something that isn't a usable question.
    nonisolated static let fallbackQuestions = [
        "Tell me about a time you disagreed with a teammate and how you resolved it.",
        "What's a skill you're actively working to improve, and how?",
    ]

    nonisolated static let scoringFailedMessage = "Couldn't score this one — you can retry or skip."

    static func keyRejectedMessage(_ providerName: String) -> String {
        "\(providerName) rejected the API key. Go back to fix it, or skip for now."
    }

    // MARK: Inputs

    let role: String
    let targetRoles: [String]
    let firstName: String
    let lastName: String
    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private let resolver: @MainActor () async -> ResolvedClient?
    @ObservationIgnored private let clock: () -> Date

    // MARK: State

    private(set) var phase: Phase = .intro
    private(set) var questions: [String] = []
    private(set) var answers: [String] = []
    private(set) var answerWasTrimmed = false
    private(set) var startTime: Date?
    private(set) var scoringStartedAt: Date?
    private(set) var scoredSession: InterviewSession?
    private(set) var resolved: ResolvedClient?
    private(set) var discarded = false

    /// The editor text. Capped at `maxAnswerLength`. The `count >` guard is
    /// what ends the re-entrant didSet after the truncating assignment.
    var inputText = "" {
        didSet {
            if inputText.count > Self.maxAnswerLength {
                inputText = String(inputText.prefix(Self.maxAnswerLength))
                answerWasTrimmed = true
            }
        }
    }

    /// The raw text of the answer in flight, restored to the editor when the
    /// request is cancelled or the key is rejected.
    @ObservationIgnored private var pendingAnswerText = ""
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var retiredWork: [Task<Void, Never>] = []
    @ObservationIgnored private var runID = 0

    init(role: String,
         targetRoles: [String] = [],
         firstName: String,
         lastName: String,
         database: AppDatabase,
         resolver: @escaping @MainActor () async -> ResolvedClient?,
         clock: @escaping () -> Date = Date.init) {
        self.role = role.trimmingCharacters(in: .whitespacesAndNewlines)
        self.targetRoles = targetRoles
        self.firstName = firstName
        self.lastName = lastName
        self.database = database
        self.resolver = resolver
        self.clock = clock
    }

    // MARK: Derived

    var currentQuestion: String? {
        switch phase {
        case .asking(let i), .thinking(let i):
            return questions.indices.contains(i) ? questions[i] : nil
        default:
            return nil
        }
    }

    var canSubmit: Bool {
        guard case .asking = phase else { return false }
        return !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// True while a network call or the resolver is running.
    var isBusy: Bool {
        switch phase {
        case .resolving, .thinking, .scoring: return true
        default: return false
        }
    }

    // MARK: Entry points (synchronous)

    /// Resolves the AI client and asks Q1. No-op unless in `.intro` or `.unavailable`.
    func start() {
        guard !discarded else { return }
        switch phase {
        case .intro, .unavailable: break
        default: return
        }
        questions = []
        answers = []
        resolved = nil
        scoredSession = nil
        phase = .resolving
        let id = bumpRun()
        work = Task { [weak self] in await self?.resolveAndAsk(id) }
    }

    /// Records the answer to the current question and asks the next one, or
    /// scores after the third. No-op unless in `.asking` with a non-blank answer.
    func submit() {
        guard !discarded, case .asking(let i) = phase, resolved != nil else { return }
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        answers.append(trimmed)
        pendingAnswerText = inputText
        inputText = ""
        answerWasTrimmed = false

        if answers.count < Self.questionCount {
            phase = .thinking(i)
            let id = bumpRun()
            work = Task { [weak self] in await self?.followUp(i, id) }
        } else {
            phase = .scoring
            scoringStartedAt = clock()
            let id = bumpRun()
            work = Task { [weak self] in await self?.score(id) }
        }
    }

    /// Scores again after a failure, keeping the three answers.
    func retry() {
        guard !discarded, case .failed = phase,
              answers.count == Self.questionCount, resolved != nil else { return }
        phase = .scoring
        scoringStartedAt = clock()
        let id = bumpRun()
        work = Task { [weak self] in await self?.score(id) }
    }

    /// Stops the call in flight and returns to a stable phase. A pending
    /// answer is popped and put back in the editor, so resubmitting gives
    /// exactly one answer per question.
    func cancel() {
        _ = bumpRun()
        switch phase {
        case .thinking(let i):
            popPendingAnswer()
            phase = .asking(i)
        case .scoring:
            popPendingAnswer()
            phase = .asking(max(answers.count, 0))
        case .resolving:
            phase = .intro
        default:
            break
        }
    }

    /// Cancels and drops the result for good. Called only after onboarding
    /// finished through Skip.
    func discard() {
        cancel()
        discarded = true
        scoredSession = nil
    }

    // MARK: Saving

    /// The session to save, or nil: only a genuine score from a run that
    /// wasn't skipped. FeedbackGenerator's fallback result is never saved.
    func sessionToSave(saveInterview: Bool) -> InterviewSession? {
        guard saveInterview, !discarded, phase == .scored,
              let session = scoredSession,
              ScorecardCardModel.isShareable(session) else { return nil }
        return session
    }

    /// Saves the scored session without writing a benchmark signal.
    func save(to store: SessionStore, saveInterview: Bool) async throws {
        guard let session = sessionToSave(saveInterview: saveInterview) else { return }
        try await store.save(session, recordBenchmarkSignal: false)
    }

    // MARK: Test hooks

    /// `start()` and wait for it to settle.
    func run() async {
        start()
        await waitForPendingWork()
    }

    /// `submit()` and wait for it to settle.
    func submitAnswer() async {
        submit()
        await waitForPendingWork()
    }

    /// Waits for the current task and any cancelled ones still unwinding.
    func waitForPendingWork() async {
        let tasks = retiredWork + [work].compactMap { $0 }
        retiredWork.removeAll()
        for task in tasks { await task.value }
    }

    // MARK: Scoring progress copy

    func scoringElapsedText(now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(scoringStartedAt ?? now)))
        return String(format: "Scoring your answers… %d:%02d", seconds / 60, seconds % 60)
    }

    func scoringSlowHint(now: Date) -> String? {
        guard let started = scoringStartedAt,
              now.timeIntervalSince(started) >= Self.slowScoringThreshold else { return nil }
        return "Local models can take a minute or two. You can skip and find practice under Interviews."
    }

    // MARK: Async bodies

    private func resolveAndAsk(_ id: Int) async {
        let result = await resolver()
        guard isCurrent(id) else { return }
        guard let result else {
            phase = .unavailable(.noProvider)
            return
        }
        resolved = result
        startTime = clock()
        questions = [Self.firstQuestion(role: role)]
        phase = .asking(0)
    }

    private func followUp(_ index: Int, _ id: Int) async {
        guard let resolved else { return }
        let prompt = Self.followUpPrompt(role: role, questions: questions, answers: answers)
        var next: String?
        do {
            let raw = try await resolved.client.complete(
                prompt: prompt, systemPrompt: nil,
                model: resolved.modelID, timeout: Self.followUpTimeout
            )
            next = Self.sanitizeQuestion(raw)
        } catch {
            guard isCurrent(id) else { return }
            if Self.isAuthError(error) {
                popPendingAnswer()
                phase = .unavailable(.keyRejected(providerName: resolved.client.provider.displayName))
                return
            }
        }
        guard isCurrent(id) else { return }
        let fallbackIndex = min(max(index, 0), Self.fallbackQuestions.count - 1)
        questions.append(next ?? Self.fallbackQuestions[fallbackIndex])
        phase = .asking(index + 1)
    }

    private func score(_ id: Int) async {
        guard let resolved else { return }
        let transcript = Self.transcript(questions: questions, answers: answers)
        let config = Self.interviewConfig(role: role)
        let profile = await loadProfile()
        guard isCurrent(id) else { return }

        do {
            let generator = FeedbackGenerator(aiClient: resolved.client, modelID: resolved.modelID)
            var session = try await generator.generate(transcript: transcript, config: config, profile: profile)
            guard isCurrent(id) else { return }
            let now = clock()
            session.durationSeconds = max(0, Int(now.timeIntervalSince(startTime ?? now)))
            session.mode = InterviewMode.text.rawValue
            session.aiProvider = resolved.client.provider.rawValue
            session.aiModel = resolved.modelID
            scoredSession = session
            phase = .scored
        } catch {
            guard isCurrent(id), !(error is CancellationError) else { return }
            phase = .failed(Self.isAuthError(error)
                ? Self.keyRejectedMessage(resolved.client.provider.displayName)
                : Self.scoringFailedMessage)
        }
    }

    // MARK: Helpers

    private func bumpRun() -> Int {
        if let work {
            work.cancel()
            retiredWork.append(work)
        }
        work = nil
        runID += 1
        return runID
    }

    private func isCurrent(_ id: Int) -> Bool {
        id == runID && !Task.isCancelled && !discarded
    }

    private func popPendingAnswer() {
        if !answers.isEmpty { answers.removeLast() }
        inputText = pendingAnswerText
    }

    private func loadProfile() async -> UserProfile {
        var profile = (try? await ProfileStore(database: database).fetch()) ?? Self.emptyProfile()
        let first = firstName.trimmingCharacters(in: .whitespaces)
        let last = lastName.trimmingCharacters(in: .whitespaces)
        if !first.isEmpty { profile.firstName = first }
        if !last.isEmpty { profile.lastName = last }
        let roles = targetRoles.isEmpty ? (role.isEmpty ? [] : [role]) : targetRoles
        if !roles.isEmpty { profile.targetRoles = JSONStringArray(value: roles) }
        return profile
    }

    // MARK: Pure helpers (static, tested directly)

    static func firstQuestion(role: String) -> String {
        let trimmed = role.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "To kick things off: tell me about a recent project you're proud of, and what your role in it was."
        }
        return "To kick things off: tell me about a recent project you're proud of as a \(trimmed), and what your role in it was."
    }

    /// The text mock interview's interviewer prompt, narrowed to one question.
    static func followUpPrompt(role: String, questions: [String], answers: [String]) -> String {
        var lines: [String] = []
        for (i, q) in questions.enumerated() {
            lines.append("assistant: \(q)")
            if answers.indices.contains(i) { lines.append("user: \(answers[i])") }
        }
        let roleLine = role.isEmpty ? "" : "Target role: \(role)\n"
        return """
        You are conducting a \(InterviewType.behavioral.rawValue) interview at \(DifficultyLevel.mid.rawValue) level.
        Ask follow-up questions based on the candidate's responses. Be professional but friendly.
        Ask ONE question at a time. Do not provide feedback yet.
        \(roleLine)
        Conversation:
        \(lines.joined(separator: "\n"))

        Reply with only the question.
        """
    }

    static func transcript(questions: [String], answers: [String]) -> [TranscriptEntry] {
        var entries: [TranscriptEntry] = []
        for (i, q) in questions.enumerated() {
            entries.append(TranscriptEntry(role: "model", text: q, timestamp: Double(entries.count)))
            if answers.indices.contains(i) {
                entries.append(TranscriptEntry(role: "user", text: answers[i], timestamp: Double(entries.count)))
            }
        }
        return entries
    }

    static func interviewConfig(role: String) -> InterviewConfig {
        InterviewConfig(
            type: .behavioral,
            difficulty: .mid,
            language: .english,
            jobDescription: role.isEmpty ? "" : "Target role: \(role)",
            resumeContext: "",
            templateId: templateId,
            mode: .text
        )
    }

    static func isAuthError(_ error: Error) -> Bool {
        guard let error = error as? AIClientError else { return false }
        switch error {
        case .noAPIKey:
            return true
        case .serverError(let code, let message):
            if code == 401 || code == 403 { return true }
            // Gemini answers an invalid key with 400 API_KEY_INVALID.
            return code == 400 && (message.contains("API_KEY_INVALID") || message.contains("API key not valid"))
        default:
            return false
        }
    }

    /// Pulls one usable question out of a model reply, or nil.
    ///
    /// 1. drop `<think>` reasoning; 2. drop markdown emphasis and
    /// `Question:` / `Q2:` prefixes; 3. take the first sentence ending in `?`
    /// that is 15–300 characters long.
    static func sanitizeQuestion(_ raw: String) -> String? {
        let stripped = ThinkStrippingClient.stripThinking(raw)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "`", with: "")

        let prefix = #"^\s*(?:[#>\-]+\s*)?(?:(?:follow[- ]?up\s+)?question(?:\s*\d+)?|q\d+)\s*[:.)\-]\s*"#
        for rawLine in stripped.components(separatedBy: .newlines) {
            let line = rawLine
                .replacingOccurrences(of: prefix, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespaces)
            guard line.contains("?") else { continue }
            for sentence in splitSentences(line) {
                let cleaned = sentence.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' ").union(.whitespaces))
                guard cleaned.hasSuffix("?"), (15...300).contains(cleaned.count) else { continue }
                return cleaned
            }
        }
        return nil
    }

    private static func splitSentences(_ line: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        var previous: Character?
        for ch in line {
            if ch.isWhitespace, let p = previous, ".!?".contains(p) {
                sentences.append(current)
                current = ""
            } else {
                current.append(ch)
            }
            previous = ch
        }
        if !current.isEmpty { sentences.append(current) }
        return sentences
    }

    /// The same minimal profile the text mock interview falls back to.
    static func emptyProfile() -> UserProfile {
        UserProfile(
            firstName: "", lastName: "", email: "", phone: "", location: "",
            linkedinUrl: "", githubUrl: "", portfolioUrl: "", currentRole: "",
            experienceYears: 0, targetRoles: JSONStringArray(), skillsPrimary: JSONStringArray(), skillsSecondary: JSONStringArray(),
            idealJobDescription: "", resumePath: "", resumeText: "", minMatchScore: 50,
            remoteOnly: false, preferredLocations: JSONStringArray(), excludedCompanies: JSONStringArray(),
            favoriteCompanies: JSONStringArray(), commonAnswers: "{}", greenhouseSlugs: JSONStringArray(),
            leverSlugs: JSONStringArray(), customCareerPages: JSONStringArray(), searchQueries: JSONStringArray(),
            searchLocations: JSONStringArray(), searchDistanceMiles: 50, searchResultsPerQuery: 25,
            searchSalaryMin: 0, discoverIntervalHours: 6, scoreIntervalMinutes: 30,
            scheduleEnabled: false, maxApplicationsPerDay: 10, minDelaySeconds: 5,
            maxDelaySeconds: 15, workAuthorization: "us_citizen"
        )
    }
}

#if DEBUG
extension FirstInterviewViewModel {
    /// A view model parked in `phase`, for SwiftUI previews only.
    static func preview(_ phase: Phase, shareable: Bool = true) -> FirstInterviewViewModel {
        let vm = FirstInterviewViewModel(
            role: "Product Designer", firstName: "Ada", lastName: "Lovelace",
            database: try! AppDatabase.makeEmpty(),
            resolver: { nil }
        )
        vm.questions = [
            firstQuestion(role: "Product Designer"),
            "How did you decide which user problem to tackle first?",
            fallbackQuestions[1],
        ]
        switch phase {
        case .asking(let i), .thinking(let i):
            vm.questions = Array(vm.questions.prefix(i + 1))
            vm.answers = Array(repeating: "I led the redesign of our onboarding flow.", count: i)
            if case .thinking = phase {
                vm.answers.append("I interviewed ten new users first.")
            }
        case .scoring, .scored, .failed:
            vm.answers = Array(repeating: "I led the redesign of our onboarding flow.", count: 3)
        default:
            break
        }
        if case .scoring = phase {
            vm.scoringStartedAt = Date().addingTimeInterval(-42)
        }
        if case .scored = phase {
            vm.scoredSession = previewSession(shareable: shareable)
        }
        vm.phase = phase
        return vm
    }

    private static func previewSession(shareable: Bool) -> InterviewSession {
        let categories = shareable
            ? #"[{"category":"Technical","score":78,"feedback":"Good depth."},{"category":"Communication","score":84,"feedback":"Clear."},{"category":"Problem Solving","score":80,"feedback":"Structured."}]"#
            : #"[{"category":"Technical","score":50,"feedback":"\#(FeedbackGenerator.fallbackFeedbackMarker)"}]"#
        return InterviewSession(
            id: "preview", date: "2026-10-11T10:00:00Z", durationSeconds: 75,
            interviewType: "behavioral", difficulty: "mid", language: "English",
            overallScore: shareable ? 81 : 50, categoryScores: categories,
            strengths: #"["Concrete examples"]"#, weaknesses: #"["Quantify impact"]"#,
            suggestedAnswers: "[]",
            summary: shareable ? "Clear, structured answers with good examples." : "",
            transcript: "[]", recordingPath: nil, jobDescription: "", resumeContext: "",
            templateId: templateId, applicationId: nil, aiProvider: "ollama",
            aiModel: "qwen3:4b", mode: "text", updatedAt: nil
        )
    }
}
#endif
