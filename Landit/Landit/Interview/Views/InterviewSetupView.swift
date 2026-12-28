import SwiftUI

struct InterviewSetupView: View {
    @State private var interviewType: InterviewType = .technical
    @State private var difficulty: DifficultyLevel = .mid
    @State private var language: SupportedLanguage = .english
    @State private var jobDescription: String = ""
    @State private var resumeContext: String = ""
    @State private var interviewMode: InterviewMode = .text
    @State private var showInterviewSheet = false
    @State private var hasGeminiKey = false
    @State private var recordingEnabled: Bool = UserDefaults.standard.object(forKey: UserDefaultsKey.recordingEnabled) as? Bool ?? true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                AISectionHeader(
                    title: "Interview Practice",
                    tagline: "AI-powered mock interviews tailored to your target role",
                    icon: "waveform.and.mic",
                    tint: .landitPurple
                )

                // Interview type cards
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    Text("Interview Type")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    HStack(spacing: LanditSpacing.md) {
                        ForEach(InterviewType.allCases, id: \.self) { type in
                            typeCard(type)
                        }
                    }
                }

                // Difficulty
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    Text("Difficulty")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    HStack(spacing: LanditSpacing.md) {
                        ForEach(DifficultyLevel.allCases, id: \.self) { level in
                            difficultyPill(level)
                        }
                    }
                }

                // Interview Mode
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    Text("Mode")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    HStack(spacing: LanditSpacing.md) {
                        ForEach(InterviewMode.allCases) { mode in
                            modeCard(mode)
                        }
                    }
                    if !hasGeminiKey {
                        Text("Text practice can use a local model. Voice and video require a Gemini key in Settings → AI.")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitYellow)
                    }
                }

                HStack(spacing: LanditSpacing.xl) {
                    // Language
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        Text("Language")
                            .font(.landitSmall)
                            .foregroundStyle(Color.landitTextSecondary)
                        Picker("Language", selection: $language) {
                            ForEach(SupportedLanguage.allCases, id: \.self) { lang in
                                Text(lang.rawValue).tag(lang)
                            }
                        }
                        .pickerStyle(.menu).labelsHidden()
                        .frame(width: 200)
                    }
                }

                // Job description
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Job Description (optional)")
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitTextSecondary)
                    TextEditor(text: $jobDescription)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                        .scrollContentBackground(.hidden)
                        .padding(LanditSpacing.sm)
                        .background(Color.landitInput)
                        .cornerRadius(LanditRadius.md)
                        .frame(height: 100)
                }

                // Resume context
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Resume / Background (optional)")
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitTextSecondary)
                    ZStack(alignment: .topLeading) {
                        if resumeContext.isEmpty {
                            Text("Paste your resume or key background details here...")
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextSecondary)
                                .padding(LanditSpacing.sm)
                                .padding(.top, 2)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $resumeContext)
                            .font(.landitBody)
                            .foregroundStyle(Color.landitTextPrimary)
                            .scrollContentBackground(.hidden)
                            .padding(LanditSpacing.sm)
                    }
                    .background(Color.landitInput)
                    .cornerRadius(LanditRadius.md)
                    .frame(height: 100)
                }

                // Recording toggle (live modes only)
                if interviewMode != .text {
                    HStack {
                        Image(systemName: recordingEnabled ? "record.circle.fill" : "record.circle")
                            .font(.system(size: 14))
                            .foregroundStyle(recordingEnabled ? Color.landitRed : Color.landitTextSecondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Record this interview")
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextPrimary)
                            Text("Enables AI transcript and analysis after session")
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                        Spacer()
                        Toggle("", isOn: $recordingEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .onChange(of: recordingEnabled) { _, newValue in
                                UserDefaults.standard.set(newValue, forKey: UserDefaultsKey.recordingEnabled)
                            }
                    }
                    .padding(LanditSpacing.md)
                    .background(Color.landitCard)
                    .cornerRadius(LanditRadius.md)
                }

                // Start button
                HStack {
                    Spacer()
                    Button {
                        showInterviewSheet = true
                    } label: {
                        HStack {
                            Image(systemName: interviewMode == .text ? "bubble.left" : "mic.fill")
                            Text("Start Interview")
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.actionInk)
                        .padding(.horizontal, LanditSpacing.xxl)
                        .padding(.vertical, LanditSpacing.md)
                        .background(Color.landitGreen)
                        .cornerRadius(LanditRadius.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(interviewMode.requiresGemini && !hasGeminiKey)
                    Spacer()
                }
            }
            .padding(LanditSpacing.xl)
        }
        .background(Color.landitBg)
        .task {
            let keychain = KeychainService()
            hasGeminiKey = (try? keychain.getAPIKey(for: .gemini)) != nil
        }
        .sheet(isPresented: $showInterviewSheet) {
        } content: {
            let config = InterviewConfig(
                type: interviewType,
                difficulty: difficulty,
                language: language,
                jobDescription: jobDescription,
                resumeContext: resumeContext,
                mode: interviewMode
            )
            if interviewMode == .text {
                MockInterviewSheet(config: config)
            } else {
                LiveInterviewView(config: config)
            }
        }
    }

    private func typeCard(_ type: InterviewType) -> some View {
        Button { interviewType = type } label: {
            VStack(spacing: LanditSpacing.sm) {
                Image(systemName: type.icon)
                    .font(.system(size: 24))
                    .foregroundStyle(interviewType == type ? Color.landitGreen : Color.landitTextSecondary)
                Text(type.rawValue.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(interviewType == type ? Color.landitTextPrimary : Color.landitTextSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(LanditSpacing.lg)
            .background(interviewType == type ? Color.landitGreen.opacity(0.1) : Color.landitCard)
            .cornerRadius(LanditRadius.md)
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(interviewType == type ? Color.landitGreen : Color.landitBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(interviewType == type ? .isSelected : [])
    }

    private func modeCard(_ mode: InterviewMode) -> some View {
        let selected = interviewMode == mode
        let disabled = mode.requiresGemini && !hasGeminiKey
        return Button { interviewMode = mode } label: {
            VStack(spacing: LanditSpacing.sm) {
                Image(systemName: disabled ? "lock" : mode.icon)
                    .font(.system(size: 24))
                    .foregroundStyle(disabled ? Color.landitTextSecondary : (selected ? Color.landitPurple : Color.landitTextSecondary))
                Text(mode.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(disabled ? Color.landitTextSecondary : (selected ? Color.landitTextPrimary : Color.landitTextSecondary))

            }
            .frame(maxWidth: .infinity)
            .padding(LanditSpacing.lg)
            .background(selected ? Color.landitPurple.opacity(0.1) : Color.landitCard)
            .cornerRadius(LanditRadius.md)
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(selected ? Color.landitPurple : Color.landitBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(disabled)
    }

    private func difficultyPill(_ level: DifficultyLevel) -> some View {
        Button { difficulty = level } label: {
            Text(level.rawValue.capitalized)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(difficulty == level ? Color.actionInk : Color.landitTextSecondary)
                .padding(.horizontal, LanditSpacing.lg)
                .padding(.vertical, LanditSpacing.sm)
                .background(difficulty == level ? Color.landitBlue : Color.landitCard)
                .cornerRadius(LanditRadius.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(difficulty == level ? .isSelected : [])
    }
}

// MARK: - Mock Interview Sheet

@MainActor @Observable
final class MockInterviewViewModel {
    var messages: [ChatMessage] = []
    var inputText = ""
    var isStreaming = false
    var isGeneratingFeedback = false
    var feedbackGenerated = false
    var sessionResult: InterviewSession?
    var noKeyMessage: String?

    var aiClient: AIClientProtocol?
    var aiModelID: String?
    var config: InterviewConfig?
    private var startTime = Date()
    @ObservationIgnored var makeDatabase: () -> AppDatabase = { AppDatabase.shared }

    func start(
        config: InterviewConfig,
        resolveClient: @MainActor () -> (client: AIClientProtocol, modelID: String)? = {
            AIClientFactory.client(for: .analyzer)
        }
    ) {
        self.config = config
        self.startTime = Date()

        // Mock interviews are text-only chat → smart tier via router.
        if let resolved = resolveClient() {
            aiClient = resolved.client
            aiModelID = resolved.modelID
        }

        if aiClient == nil {
            noKeyMessage = "Choose a local model or cloud provider in Settings → AI."
            return
        }

        // Initial AI message
        messages.append(ChatMessage(
            role: "assistant",
            text: "Welcome to your \(config.type.displayName) interview (\(config.difficulty.displayName)). Let's begin. Tell me about yourself and your background.",
            timestamp: Date()
        ))
    }

    func sendMessage() async {
        guard !inputText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        guard !isStreaming else { return }
        guard let client = aiClient, let config else { return }
        let userMessage = inputText
        inputText = ""

        messages.append(ChatMessage(role: "user", text: userMessage, timestamp: Date()))
        isStreaming = true

        let context = messages.suffix(20).map { "\($0.role): \($0.text)" }.joined(separator: "\n")
        let prompt = """
        You are conducting a \(config.type.rawValue) interview at \(config.difficulty.rawValue) level.
        Ask follow-up questions based on the candidate's responses. Be professional but friendly.
        Ask ONE question at a time. Do not provide feedback yet.

        \(config.jobDescription.isEmpty ? "" : "Job context: \(config.jobDescription.prefix(1000))")

        Conversation:
        \(context)
        """

        let modelID = aiModelID
        do {
            let response = try await client.complete(prompt: prompt, systemPrompt: nil, model: modelID, timeout: 60)
            messages.append(ChatMessage(role: "assistant", text: response, timestamp: Date()))
        } catch {
            messages.append(ChatMessage(role: "assistant", text: "Sorry, I had trouble generating a response. Please try again.", timestamp: Date()))
        }
        isStreaming = false
    }

    func endInterview() async {
        guard !isGeneratingFeedback, !feedbackGenerated else { return }
        guard !isStreaming else {
            ToastManager.shared.show("Wait for the current response to finish", style: .warning)
            return
        }
        guard let client = aiClient, let config else { return }
        isGeneratingFeedback = true
        feedbackGenerated = false
        sessionResult = nil

        let transcript = messages.enumerated().map { i, msg in
            TranscriptEntry(role: msg.role == "user" ? "user" : "model", text: msg.text, timestamp: Double(i))
        }

        let database = makeDatabase()
        let profileStore = ProfileStore(database: database)
        let profile = (try? await profileStore.fetch()) ?? UserProfile(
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

        let duration = Int(Date().timeIntervalSince(startTime))
        let generator = FeedbackGenerator(aiClient: client, modelID: aiModelID)
        do {
            var session = try await generator.generate(transcript: transcript, config: config, profile: profile)
            session.durationSeconds = duration
            let sessionStore = SessionStore(database: database)
            try await sessionStore.save(session)
            sessionResult = session
            feedbackGenerated = true
        } catch {
            ToastManager.shared.show("Feedback could not be generated or saved — please try again", style: .error)
        }

        isGeneratingFeedback = false
    }
}

struct MockInterviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel = MockInterviewViewModel()
    let config: InterviewConfig

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("\(config.type.displayName) Interview")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                if !viewModel.feedbackGenerated {
                    Button {
                        Task { await viewModel.endInterview() }
                    } label: {
                        Text("End Interview")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.landitRed)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .disabled(viewModel.isGeneratingFeedback)
                }
                Button("Close") { dismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.landitTextSecondary)
            }
            .padding(LanditSpacing.lg)

            Divider().background(Color.landitBorder)

            if viewModel.isGeneratingFeedback {
                MascotLoadingView(mascot: RocketMascot(size: 90), message: "Generating feedback...")
            } else if viewModel.feedbackGenerated {
                VStack(spacing: LanditSpacing.md) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(Color.landitGreen)
                    Text("Interview Complete!")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Feedback saved to Session History.")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                    if let s = viewModel.sessionResult { ScorecardShareButtons(session: s) }
                    Button("Close") { dismiss() }
                        .buttonStyle(LanditPrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Messages
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: LanditSpacing.md) {
                            ForEach(viewModel.messages) { message in
                                interviewBubble(message)
                                    .id(message.id)
                            }
                            if viewModel.isStreaming {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text("Thinking...")
                                        .font(.landitCaption)
                                        .foregroundStyle(Color.landitTextSecondary)
                                    Spacer()
                                }
                                .padding(.horizontal, LanditSpacing.lg)
                            }
                        }
                        .padding(LanditSpacing.lg)
                    }
                    .onChange(of: viewModel.messages.count) { _, _ in
                        if let last = viewModel.messages.last {
                            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                }

                if let noKeyMessage = viewModel.noKeyMessage {
                    Text(noKeyMessage)
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitRed)
                        .padding(.horizontal, LanditSpacing.lg)
                }

                Divider().background(Color.landitBorder)

                // Input
                HStack(spacing: LanditSpacing.sm) {
                    TextField("Type your answer...", text: $viewModel.inputText)
                        .textFieldStyle(.plain)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                        .padding(LanditSpacing.md)
                        .background(Color.landitInput)
                        .cornerRadius(LanditRadius.md)
                        .onSubmit {
                            Task { await viewModel.sendMessage() }
                        }
                    Button {
                        Task { await viewModel.sendMessage() }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(viewModel.inputText.isEmpty ? Color.landitTextSecondary : Color.landitBlue)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.inputText.isEmpty || viewModel.isStreaming)
                }
                .padding(LanditSpacing.lg)
            }
        }
        .frame(minWidth: 600, minHeight: 500)
        .background(Color.landitBg)
        .task {
            viewModel.start(config: config)
        }
    }

    private func interviewBubble(_ message: ChatMessage) -> some View {
        HStack {
            if message.role == "user" { Spacer(minLength: 80) }
            VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: LanditSpacing.xs) {
                Text(message.text)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextPrimary)
                    .textSelection(.enabled)
                Text(message.timestamp, style: .time)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitTextSecondary)
            }
            .padding(LanditSpacing.md)
            .background(message.role == "user" ? Color.landitBlue.opacity(0.15) : Color.landitCard)
            .cornerRadius(LanditRadius.md)
            if message.role == "assistant" { Spacer(minLength: 80) }
        }
    }
}
