import SwiftUI
import os

struct ChatMessage: Identifiable {
    let id = UUID()
    let role: String  // "user" or "assistant"
    let text: String
    let timestamp: Date
}

@MainActor @Observable
final class CareerCoachViewModel {
    var messages: [ChatMessage] = []
    var inputText: String = ""
    var isStreaming: Bool = false
    var coachMode: CoachMode = .text
    var isVoiceActive = false
    var voiceTranscript: [LiveTranscriptEntry] = []
    var currentCoachSpeech: String = ""
    var currentUserSpeech: String = ""
    private var isCoachSpeaking = false {
        didSet { let value = isCoachSpeaking; coachSpeakingSnapshot.withLock { $0 = value } }
    }

    enum CoachMode: String, CaseIterable {
        case text = "Text"
        case voice = "Voice"
    }

    var aiClient: AIClientProtocol?
    var aiModelID: String?
    private var userContext: String = ""
    private var liveClient: GeminiLiveClient?
    private let audioEngine = AudioEngine()

    // Audio thread snapshot — read from capture callback, written on @MainActor via didSet.
    // Lock-backed so the real-time audio thread reads it without touching the
    // observation registrar or MainActor state.
    @ObservationIgnored private nonisolated let coachSpeakingSnapshot = OSAllocatedUnfairLock(initialState: false)

    func setup(aiClient: AIClientProtocol, modelID: String? = nil) {
        self.aiClient = aiClient
        self.aiModelID = modelID
        if messages.isEmpty {
            messages.append(ChatMessage(
                role: "assistant",
                text: "Hi! I'm your career coach. I know your profile, interview history, and job preferences. Ask me anything — interview strategy, resume tips, salary negotiation, or career direction.",
                timestamp: Date()
            ))
        }
    }

    func loadContext() async {
        let db = AppDatabase.shared
        let profileStore = ProfileStore(database: db)
        let sessionStore = SessionStore(database: db)
        let appStore = ApplicationStore(database: db)

        var parts: [String] = []

        if let profile = try? await profileStore.fetch() {
            var profileParts: [String] = []
            if !profile.firstName.isEmpty { profileParts.append("Name: \(profile.firstName) \(profile.lastName)") }
            if !profile.currentRole.isEmpty { profileParts.append("Current role: \(profile.currentRole)") }
            if profile.experienceYears > 0 { profileParts.append("Experience: \(profile.experienceYears) years") }
            if !profile.targetRoles.isEmpty { profileParts.append("Target roles: \(profile.targetRoles.value.joined(separator: ", "))") }
            if !profile.skillsPrimary.isEmpty { profileParts.append("Primary skills: \(profile.skillsPrimary.value.joined(separator: ", "))") }
            if !profile.resumeText.isEmpty { profileParts.append("Resume summary: \(String(profile.resumeText.prefix(1500)))") }
            if !profileParts.isEmpty { parts.append("USER PROFILE:\n" + profileParts.joined(separator: "\n")) }
        }

        // Pipeline and interview context excludes sample rows (KIN-18).
        let coachContext = await CareerCoachContext.load(appStore: appStore, sessionStore: sessionStore)
        parts.append(contentsOf: coachContext.promptSections)

        userContext = parts.joined(separator: "\n\n")
    }

    private func buildSystemPrompt() -> String {
        Self.systemPrompt(userContext: userContext)
    }

    nonisolated static func systemPrompt(userContext: String) -> String {
        """
        You are a knowledgeable, supportive career coach. You have access to this user's profile, interview history, and job search data. Use this context to give personalized, specific advice.

        \(userContext)

        Guidelines:
        - Reference their specific skills, target roles, and interview performance when relevant
        - Be encouraging but honest — if their interview scores need improvement, say so constructively
        - Give actionable, concrete advice (not generic platitudes)
        - Keep responses concise (2-4 paragraphs max unless they ask for detail)
        - Help with: interview prep, resume optimization, salary negotiation, career strategy, job search tactics, networking
        """
    }

    func sendMessage() async {
        guard !inputText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        guard let client = aiClient else { return }
        let userMessage = inputText
        inputText = ""

        messages.append(ChatMessage(role: "user", text: userMessage, timestamp: Date()))
        isStreaming = true

        let context = messages.suffix(20).map { "\($0.role): \($0.text)" }.joined(separator: "\n")
        let prompt = """
        Conversation so far:
        \(context)

        Respond helpfully and concisely.
        """

        let modelID = aiModelID
        do {
            let response = try await client.complete(prompt: prompt, systemPrompt: buildSystemPrompt(), model: modelID, timeout: 60)
            messages.append(ChatMessage(role: "assistant", text: response, timestamp: Date()))
        } catch {
            messages.append(ChatMessage(role: "assistant", text: "Sorry, I encountered an error. Please try again.", timestamp: Date()))
        }

        isStreaming = false
    }

    // MARK: - Voice Mode

    func startVoiceSession() async {
        let keychain = KeychainService()
        guard let geminiKey = try? keychain.getAPIKey(for: .gemini) else { return }

        let client = GeminiLiveClient(apiKey: geminiKey)
        liveClient = client

        // Setup callbacks
        await client.setCallbacks(
            onAudioData: { [weak self] data in
                guard let self else { return }
                // Schedule audio on main thread to avoid racing with AudioEngine methods
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isCoachSpeaking = true
                    self.audioEngine.scheduleAudioChunk(data)
                }
            },
            onInputTranscript: { [weak self] text, isFinal in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if isFinal {
                        let finalText = self.currentUserSpeech.isEmpty ? text : self.currentUserSpeech
                        if !finalText.isEmpty {
                            self.voiceTranscript.append(LiveTranscriptEntry(role: "user", text: finalText, timestamp: 0))
                        }
                        self.currentUserSpeech = ""
                    } else {
                        self.currentUserSpeech = text
                    }
                }
            },
            onOutputTranscript: { [weak self] text, isFinal in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if isFinal {
                        let finalText = self.currentCoachSpeech.isEmpty ? text : self.currentCoachSpeech
                        if !finalText.isEmpty {
                            self.voiceTranscript.append(LiveTranscriptEntry(role: "model", text: finalText, timestamp: 0))
                        }
                        self.currentCoachSpeech = ""
                    } else {
                        self.currentCoachSpeech = text
                    }
                }
            },
            onTurnComplete: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isCoachSpeaking = false
                    if !self.currentCoachSpeech.isEmpty {
                        self.voiceTranscript.append(LiveTranscriptEntry(role: "model", text: self.currentCoachSpeech, timestamp: 0))
                        self.currentCoachSpeech = ""
                    }
                }
            },
            onInterrupted: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.isCoachSpeaking = false
                    self?.audioEngine.resetPlaybackTiming()
                }
            }
        )

        let instruction = """
        You are a warm, knowledgeable career coach having a voice conversation. Your name is Coach.

        \(userContext)

        Guidelines:
        - Start by greeting the user and asking what they'd like to work on today
        - Reference their profile, skills, and interview history when giving advice
        - Be conversational and encouraging — this is a voice chat, keep responses natural and concise
        - One topic at a time, ask follow-up questions to understand their needs
        - Help with: interview prep, resume tips, salary negotiation, career strategy, job search
        """

        do {
            try await client.connect(systemInstruction: instruction)

            let deadline = Date().addingTimeInterval(15)
            var currentState = await client.connectionState
            while currentState != .ready && Date() < deadline {
                try? await Task.sleep(for: .milliseconds(100))
                currentState = await client.connectionState
            }

            guard currentState == .ready else { return }

            audioEngine.setupPlayback()
            try audioEngine.startCapture { [weak self] buffer in
                guard let self, !self.coachSpeakingSnapshot.withLock({ $0 }) else { return }
                if let pcm16 = self.audioEngine.convertToPCM16At16kHz(buffer) {
                    Task { await client.sendAudio(pcm16Data: pcm16) }
                }
            }

            isVoiceActive = true
            await client.sendText("Hello, I'm ready to chat.")
        } catch {
            if let lc = liveClient { await lc.disconnect() }
            liveClient = nil
            ToastManager.shared.show("Couldn't start voice session — check your microphone", style: .error)
        }
    }

    func stopVoiceSession() async {
        if let client = liveClient { await client.disconnect() }
        liveClient = nil
        audioEngine.stopCapture()
        audioEngine.stopPlayback()
        isVoiceActive = false
    }
}

struct CareerCoachView: View {
    @State private var viewModel = CareerCoachViewModel()
    @State private var noKeyMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: LanditSpacing.md) {
                AISectionHeader(
                    title: "Career Coach",
                    tagline: "Your 24/7 AI mentor — ask anything about your job search",
                    icon: "bubble.left.and.text.bubble.right",
                    tint: .landitOrange
                )

                Picker("Mode", selection: $viewModel.coachMode) {
                    Text("Text").tag(CareerCoachViewModel.CoachMode.text)
                    Text("Voice").tag(CareerCoachViewModel.CoachMode.voice)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)

                if viewModel.coachMode == .text {
                    AIModelPicker(feature: .coach)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(hex: "8E75B2"))
                        Text("Gemini Live")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(hex: "8E75B2").opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                Spacer()

                if viewModel.coachMode == .text {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            viewModel.messages.removeAll()
                        }
                    } label: {
                        Label("New Chat", systemImage: "plus.bubble")
                            .font(.landitSmall)
                    }
                    .buttonStyle(LanditSecondaryButtonStyle())
                }
            }
            .padding(LanditSpacing.lg)

            Divider().background(Color.landitBorder)

            if viewModel.coachMode == .text {
                textChatContent
            } else {
                voiceChatContent
            }
        }
        .background(Color.landitBg)
        .task {
            await viewModel.loadContext()
            // Career coach is reasoning-heavy → smart tier via router.
            if let resolved = AIClientFactory.client(for: .coach) {
                viewModel.setup(aiClient: resolved.client, modelID: resolved.modelID)
            } else {
                noKeyMessage = "Choose a local model or cloud provider in Settings → AI."
            }
        }
    }

    @ViewBuilder
    private var textChatContent: some View {
        // Messages
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: LanditSpacing.md) {
                    ForEach(viewModel.messages) { message in
                        messageBubble(message)
                            .id(message.id)
                    }
                    if viewModel.isStreaming {
                        HStack {
                            ProgressView()
                                .controlSize(.small)
                            Text("Thinking...")
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextTertiary)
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

        Divider().background(Color.landitBorder)

        if let noKeyMessage {
            Text(noKeyMessage)
                .font(.landitSmall)
                .foregroundStyle(Color.landitRed)
                .padding(.horizontal, LanditSpacing.lg)
                .padding(.top, LanditSpacing.sm)
        }

        // Input
        HStack(spacing: LanditSpacing.sm) {
            TextField("Type a message...", text: $viewModel.inputText)
                .textFieldStyle(.plain)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .padding(LanditSpacing.md)
                .background(Color.landitInput)
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
                .overlay(
                    RoundedRectangle(cornerRadius: LanditRadius.md)
                        .stroke(Color.landitBorder.opacity(0.3), lineWidth: 0.5)
                )
                .onSubmit {
                    Task { await viewModel.sendMessage() }
                }

            Button {
                Task { await viewModel.sendMessage() }
            } label: {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(viewModel.inputText.isEmpty ? Color.landitTextTertiary : Color.landitBlue)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.inputText.isEmpty || viewModel.isStreaming)
        }
        .padding(LanditSpacing.lg)
    }

    @ViewBuilder
    private var voiceChatContent: some View {
        VStack(spacing: 0) {
            // Voice transcript
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: LanditSpacing.md) {
                        ForEach(viewModel.voiceTranscript) { entry in
                            HStack {
                                if entry.role == "user" { Spacer(minLength: 80) }
                                VStack(alignment: entry.role == "user" ? .trailing : .leading, spacing: LanditSpacing.xs) {
                                    HStack(spacing: LanditSpacing.xs) {
                                        if entry.role == "model" {
                                            Image(systemName: "sparkles")
                                                .font(.system(size: 10))
                                                .foregroundStyle(Color.landitPurple)
                                        }
                                        Text(entry.role == "user" ? "You" : "Coach")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(entry.role == "user" ? Color.landitBlue : Color.landitPurple)
                                    }
                                    Text(entry.text)
                                        .font(.landitBody)
                                        .foregroundStyle(Color.landitTextPrimary)
                                        .textSelection(.enabled)
                                }
                                .padding(LanditSpacing.md)
                                .background(entry.role == "user" ? Color.landitBlue.opacity(0.1) : Color.landitCard)
                                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
                                if entry.role == "model" { Spacer(minLength: 80) }
                            }
                            .id(entry.id)
                        }

                        // Partial speech
                        if !viewModel.currentCoachSpeech.isEmpty {
                            HStack {
                                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                                    Text("Coach")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.landitPurple)
                                    Text(viewModel.currentCoachSpeech)
                                        .font(.landitBody)
                                        .foregroundStyle(Color.landitTextSecondary)
                                        .italic()
                                }
                                .padding(LanditSpacing.md)
                                .background(Color.landitCard.opacity(0.5))
                                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
                                Spacer(minLength: 80)
                            }
                        }
                        if !viewModel.currentUserSpeech.isEmpty {
                            HStack {
                                Spacer(minLength: 80)
                                Text(viewModel.currentUserSpeech)
                                    .font(.landitBody)
                                    .foregroundStyle(Color.landitTextSecondary)
                                    .italic()
                                    .padding(LanditSpacing.md)
                                    .background(Color.landitBlue.opacity(0.05))
                                    .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
                            }
                        }
                    }
                    .padding(LanditSpacing.lg)
                }
                .onChange(of: viewModel.voiceTranscript.count) { _, _ in
                    if let last = viewModel.voiceTranscript.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }

            Divider().background(Color.landitBorder)

            // Voice controls
            HStack(spacing: LanditSpacing.xl) {
                Spacer()
                if viewModel.isVoiceActive {
                    VStack(spacing: LanditSpacing.sm) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(Color.landitGreen)
                            .symbolEffect(.pulse)
                        Text("Listening...")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitGreen)
                    }

                    Button {
                        Task { await viewModel.stopVoiceSession() }
                    } label: {
                        HStack(spacing: LanditSpacing.xs) {
                            Image(systemName: "stop.circle.fill")
                            Text("End Session")
                        }
                    }
                    .buttonStyle(LanditSecondaryButtonStyle(color: .landitRed))
                } else {
                    VStack(spacing: LanditSpacing.md) {
                        Image(systemName: "waveform.circle")
                            .font(.system(size: 48))
                            .foregroundStyle(Color.landitPurple.opacity(0.5))
                        Text("Talk to your coach using voice. Requires Gemini API key.")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextTertiary)

                        Button {
                            Task { await viewModel.startVoiceSession() }
                        } label: {
                            HStack(spacing: LanditSpacing.xs) {
                                Image(systemName: "mic.fill")
                                Text("Start Voice Session")
                            }
                        }
                        .buttonStyle(LanditPrimaryButtonStyle())
                    }
                }
                Spacer()
            }
            .padding(LanditSpacing.xl)
        }
    }

    private func messageBubble(_ message: ChatMessage) -> some View {
        HStack {
            if message.role == "user" { Spacer(minLength: 80) }

            VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: LanditSpacing.xs) {
                HStack(spacing: LanditSpacing.xs) {
                    if message.role == "assistant" {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.landitPurple)
                    }
                    Text(message.role == "user" ? "You" : "Coach")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(message.role == "user" ? Color.landitBlue : Color.landitPurple)
                }
                Text(message.text)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextPrimary)
                    .textSelection(.enabled)
                Text(message.timestamp, style: .time)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitTextTertiary)
            }
            .padding(LanditSpacing.md)
            .background(message.role == "user" ? Color.landitBlue.opacity(0.1) : Color.landitCard)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(Color.landitBorder.opacity(0.3), lineWidth: 0.5)
            )

            if message.role == "assistant" { Spacer(minLength: 80) }
        }
    }
}
