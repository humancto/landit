import Foundation
import AVFoundation
import os

/// A single entry in the live interview transcript.
struct LiveTranscriptEntry: Identifiable, Sendable {
    let id = UUID()
    let role: String   // "user" or "model"
    let text: String
    let timestamp: TimeInterval
}

/// Orchestrates the real-time audio/video interview session.
/// Equivalent to useLiveSession.ts in interview-buddy.
@MainActor @Observable
final class LiveInterviewViewModel {

    enum SessionState: Equatable {
        case idle
        case connecting
        case active
        case ending
        case ended
        case error(String)
    }

    // MARK: - Observable State

    var state: SessionState = .idle
    var elapsedTime: TimeInterval = 0
    var userAudioLevel: Float = 0
    var aiAudioLevel: Float = 0
    var isMuted: Bool = false {
        didSet { let value = isMuted; mutedSnapshot.withLock { $0 = value } }
    }
    private var isAISpeaking: Bool = false {
        didSet { let value = isAISpeaking; speakingSnapshot.withLock { $0 = value } }
    }
    var isCameraOn: Bool = true
    var connectionHealth: GeminiLiveClient.ConnectionHealth = .good
    var transcriptEntries: [LiveTranscriptEntry] = []
    var currentUserSpeech: String = ""
    var currentAISpeech: String = ""
    var proctorAlerts: [ProctorAlert] = []
    var isGeneratingFeedback = false
    var feedbackGenerated = false
    var sessionResult: InterviewSession?

    // MARK: - Recording State

    /// Whether recording is currently active.
    var isRecording: Bool = false {
        didSet { let value = isRecording; recordingSnapshot.withLock { $0 = value } }
    }
    /// Whether to record new sessions automatically.
    var recordingEnabled: Bool = UserDefaults.standard.object(forKey: UserDefaultsKey.recordingEnabled) as? Bool ?? true {
        didSet { UserDefaults.standard.set(recordingEnabled, forKey: UserDefaultsKey.recordingEnabled) }
    }

    // MARK: - Config

    let config: InterviewConfig

    // MARK: - Audio Thread Snapshots
    // These flags are read from the real-time audio capture callback (non-main thread).
    // Written on @MainActor via didSet, read on the audio thread. Each is an
    // uncontended OSAllocatedUnfairLock (Sendable), so the audio thread never touches
    // the observation registrar or MainActor state.
    @ObservationIgnored private nonisolated let mutedSnapshot = OSAllocatedUnfairLock(initialState: false)
    @ObservationIgnored private nonisolated let speakingSnapshot = OSAllocatedUnfairLock(initialState: false)
    @ObservationIgnored private nonisolated let recordingSnapshot = OSAllocatedUnfairLock(initialState: false)

    // MARK: - Engines

    private let audioEngine = AudioEngine()
    private let cameraEngine = CameraEngine()
    private let proctorEngine = ProctorEngine()
    private let liveClient: GeminiLiveClient
    private var recorder: SessionRecorder?
    private let sessionId = UUID().uuidString

    // MARK: - Recording

    private let audioRecorder = AudioRecorder()

    // MARK: - Timers & Tasks

    private var elapsedTimer: Timer?
    private var videoSendTimer: Timer?
    private var proctorTimer: Timer?
    private var startTime: Date?
    private var isHandlingConnectionError = false

    init(config: InterviewConfig, apiKey: String) {
        self.config = config
        self.liveClient = GeminiLiveClient(apiKey: apiKey)
    }

    // MARK: - Session Lifecycle

    func startSession() async {
        guard state == .idle else { return }
        state = .connecting

        if Task.isCancelled {
            await endSession()
            return
        }

        // Wire up callbacks
        await setupCallbacks()

        if Task.isCancelled || state != .connecting {
            await endSession()
            return
        }

        // Connect to Gemini Live
        let instruction = buildSystemInstruction()
        do {
            try await liveClient.connect(systemInstruction: instruction)
        } catch {
            if Task.isCancelled || state != .connecting {
                await endSession()
                return
            }
            state = .error(error.localizedDescription)
            return
        }

        if Task.isCancelled || state != .connecting {
            await endSession()
            return
        }

        // Wait for ready state (with timeout)
        let deadline = Date().addingTimeInterval(15)
        var currentState = await liveClient.connectionState
        while currentState != .ready && Date() < deadline {
            if Task.isCancelled || state != .connecting {
                await endSession()
                return
            }
            if case .error(let msg) = currentState {
                state = .error("Connection error: \(msg)")
                await liveClient.disconnect()
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
            currentState = await liveClient.connectionState
        }

        guard currentState == .ready else {
            let detail: String
            switch currentState {
            case .setupSent: detail = "Setup sent but no response from Gemini"
            case .connecting: detail = "Still connecting to WebSocket"
            case .error(let msg): detail = msg
            default: detail = "State: \(currentState)"
            }
            state = .error("Connection timed out — \(detail)")
            await liveClient.disconnect()
            return
        }

        if Task.isCancelled || state != .connecting {
            await endSession()
            return
        }

        // Setup playback engine for AI responses
        audioEngine.setupPlayback()

        // Start mic capture — also feed audio buffers to recorder
        do {
            let client = liveClient
            try audioEngine.startCapture { [weak self] buffer in
                guard let self else { return }
                // Read snapshot flags — lock-protected, safe from the audio thread
                let recording = self.recordingSnapshot.withLock { $0 }
                let muted = self.mutedSnapshot.withLock { $0 }
                let speaking = self.speakingSnapshot.withLock { $0 }
                // Always feed recorder (even when muted — captures full session)
                if recording {
                    self.audioRecorder.writeBuffer(buffer)
                }
                guard !muted, !speaking else { return }
                if let pcm16 = self.audioEngine.convertToPCM16At16kHz(buffer) {
                    Task { await client.sendAudio(pcm16Data: pcm16) }
                }
                DispatchQueue.main.async {
                    self.userAudioLevel = speaking ? 0 : self.audioEngine.audioLevel
                }
            }
        } catch {
            if Task.isCancelled || state != .connecting {
                await endSession()
                return
            }
            state = .error("Microphone access failed: \(error.localizedDescription)")
            await liveClient.disconnect()
            return
        }

        // Start camera if audio+video mode
        if config.mode == .audioVideo {
            if Task.isCancelled || state != .connecting {
                await endSession()
                return
            }
            guard cameraEngine.start(onFrame: { _ in }) else {
                state = .error("Camera could not start. Check camera permission and that no other app is using it.")
                audioEngine.stopCapture()
                audioEngine.stopPlayback()
                await liveClient.disconnect()
                return
            }
            startVideoSending()
            startProctoring()
        }

        // Start recording only when the user has enabled automatic recording.
        // The raw A/V artifact and the transcription AAC file intentionally use
        // different paths; otherwise audio-only sessions race to overwrite the
        // same `<sessionId>.m4a` file.
        if recordingEnabled {
            var recordingStarted = false
            let rec = SessionRecorder()
            let recordingMode: SessionRecorder.RecordingMode = config.mode == .audioVideo ? .audioVideo : .audioOnly
            do {
                _ = try await rec.start(mode: recordingMode, sessionId: sessionId)
                recorder = rec
                recordingStarted = true
            } catch {
                ToastManager.shared.show("Recording failed to start: \(error.localizedDescription)", style: .error)
            }

            // Start separate AAC recording for transcription + analysis.
            do {
                let quality = AudioQuality(rawValue: UserDefaults.standard.string(forKey: UserDefaultsKey.audioQuality) ?? "standard") ?? .standard
                try audioRecorder.startRecording(sessionId: sessionId, quality: quality)
                recordingStarted = true
            } catch {
                print("[LiveInterviewViewModel] AudioRecorder start failed: code \((error as NSError).code)")
            }

            guard recordingStarted else {
                state = .error("Recording could not start. Check microphone and disk permissions.")
                audioEngine.stopCapture()
                audioEngine.stopPlayback()
                cameraEngine.stop()
                await liveClient.disconnect()
                return
            }
            isRecording = true
        }

        // Start elapsed timer
        let sessionStart = Date()
        startTime = sessionStart
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.elapsedTime = Date().timeIntervalSince(sessionStart)
            }
        }

        state = .active

        // Send initial text prompt to trigger AI to introduce itself
        await liveClient.sendText("Hello, I'm ready for the interview.")
    }

    func endSession() async {
        let wasActive = state == .active
        guard wasActive || state == .connecting else { return }

        // Transition before awaiting anything so a second teardown request is
        // harmless and an in-flight start cannot continue initializing hardware.
        state = .ending

        if !wasActive {
            elapsedTimer?.invalidate()
            videoSendTimer?.invalidate()
            proctorTimer?.invalidate()
            await liveClient.disconnect()
            audioEngine.stopCapture()
            audioEngine.stopPlayback()
            cameraEngine.stop()
            state = .ended
            return
        }

        // === INSTANT TEARDOWN — user gets control back immediately ===
        elapsedTimer?.invalidate()
        videoSendTimer?.invalidate()
        proctorTimer?.invalidate()
        await liveClient.disconnect()
        audioEngine.stopCapture()
        audioEngine.stopPlayback()
        cameraEngine.stop()

        // Stop video/audio session recorder
        let recordingURL = await recorder?.stop()

        // Stop AAC audio recorder and capture output info
        let audioResult = audioRecorder.stopRecording()
        isRecording = false

        // Flush any partial speech that hasn't been finalized
        if !currentUserSpeech.isEmpty {
            transcriptEntries.append(LiveTranscriptEntry(role: "user", text: currentUserSpeech, timestamp: elapsedTime))
            currentUserSpeech = ""
        }
        if !currentAISpeech.isEmpty {
            transcriptEntries.append(LiveTranscriptEntry(role: "model", text: currentAISpeech, timestamp: elapsedTime))
            currentAISpeech = ""
        }

        // Capture transcript snapshot before going to background
        let transcript = transcriptEntries.map { entry in
            TranscriptEntry(role: entry.role, text: entry.text, timestamp: entry.timestamp)
        }
        let capturedElapsed = elapsedTime
        let capturedConfig = config
        let capturedSessionId = sessionId
        let capturedRecordingEnabled = recordingEnabled

        // Persist the durable shell before starting optional AI work. This
        // keeps a completed interview and its audio discoverable even if the
        // app is closed while feedback or transcription is running.
        let sessionStore = SessionStore(database: AppDatabase.shared)
        let placeholder = Self.placeholderSession(
            id: capturedSessionId,
            config: capturedConfig,
            duration: capturedElapsed,
            transcript: transcript,
            recordingPath: recordingURL?.path
        )
        do {
            try await sessionStore.save(placeholder)
        } catch {
            ToastManager.shared.show("Couldn't save interview session", style: .error)
        }

        // Index the audio before post-processing so a crash cannot leave a
        // valid file orphaned. The background task retries this save if the
        // initial write failed.
        var initialRecording: SessionRecording?
        if let audioResult, capturedRecordingEnabled {
            let candidate = SessionRecording(
                id: UUID().uuidString,
                sessionId: capturedSessionId,
                audioPath: "\(capturedSessionId).m4a",
                duration: audioResult.duration,
                fileSize: audioResult.fileSize,
                status: .transcribing
            )
            do {
                try await RecordingStore.shared.save(candidate)
                initialRecording = candidate
            } catch {
                ToastManager.shared.show("Couldn't index interview recording", style: .error)
            }
        }

        // Mark as ended IMMEDIATELY — user can close the sheet
        state = .ended
        isGeneratingFeedback = true
        let persistedRecording = initialRecording

        // === ALL AI WORK HAPPENS IN BACKGROUND ===
        Task { [weak self] in
            var savedSessionId: String? = placeholder.id

            // 1. Generate feedback
            var feedbackSaved = false
            if let resolved = AIClientFactory.client(for: .analyzer) {
                let profileStore = ProfileStore(database: AppDatabase.shared)
                let profile = (try? await profileStore.fetch()) ?? Self.defaultProfile()

                let generator = FeedbackGenerator(aiClient: resolved.client, modelID: resolved.modelID)
                do {
                    var session = try await generator.generate(transcript: transcript, config: capturedConfig, profile: profile)
                    // Keep one stable ID so any recording created below remains
                    // attached even when feedback is regenerated later.
                    session.id = capturedSessionId
                    session.durationSeconds = Int(capturedElapsed)
                    session.recordingPath = recordingURL?.path
                    session.mode = capturedConfig.mode.rawValue
                    session.aiProvider = "gemini"
                    session.aiModel = "gemini-3.1-flash-live-preview"

                    try await sessionStore.save(session)
                    feedbackSaved = true
                    savedSessionId = session.id

                    await MainActor.run {
                        self?.sessionResult = session
                    }
                } catch {
                    await MainActor.run { ToastManager.shared.show("Couldn't save interview feedback — the session is available to retry", style: .error) }
                }
            } else {
                await MainActor.run { ToastManager.shared.show("No AI provider is configured for interview feedback", style: .error) }
            }

            await MainActor.run {
                self?.isGeneratingFeedback = false
                self?.feedbackGenerated = feedbackSaved
            }

            // 2. Recording pipeline (transcribe → analyze)
            if let audioResult, let sid = savedSessionId, capturedRecordingEnabled {
                var recording = persistedRecording ?? SessionRecording(
                    id: UUID().uuidString,
                    sessionId: sid,
                    audioPath: "\(capturedSessionId).m4a",
                    duration: audioResult.duration,
                    fileSize: audioResult.fileSize,
                    status: .transcribing
                )
                recording.sessionId = sid
                let recordingStore = RecordingStore.shared
                if persistedRecording == nil {
                    do {
                        try await recordingStore.save(recording)
                    } catch {
                        await MainActor.run { ToastManager.shared.show("Couldn't save recording", style: .error) }
                    }
                }

                let engine = TranscriptEngine()
                let analyzer = SessionAnalyzer()

                guard let audioURL = recording.audioURL else { return }

                // Transcribe
                var segments: [TranscriptSegment]
                do {
                    segments = try await engine.transcribe(audioURL: audioURL)
                } catch {
                    // Fall back to building segments from live transcript entries
                    segments = transcript.enumerated().map { _, entry in
                        TranscriptSegment(
                            startTime: entry.timestamp,
                            endTime: entry.timestamp + 5,
                            text: entry.text,
                            speaker: entry.role == "user" ? .user : .ai,
                            confidence: 0.8
                        )
                    }
                }

                let transcriptJSON: String
                if let data = try? JSONEncoder().encode(segments),
                   let str = String(data: data, encoding: .utf8) {
                    transcriptJSON = str
                } else {
                    transcriptJSON = "[]"
                }

                recording.transcriptJSON = transcriptJSON
                recording.status = RecordingStatus.analyzing.rawValue
                do {
                    try await recordingStore.save(recording)
                } catch {
                    await MainActor.run { ToastManager.shared.show("Couldn't save transcription results", style: .error) }
                }

                // Analyze
                do {
                    let analysis = try await analyzer.analyze(
                        transcript: segments,
                        interviewType: sid,
                        difficulty: "Medium"
                    )
                    if let data = try? JSONEncoder().encode(analysis),
                       let str = String(data: data, encoding: .utf8) {
                        recording.analysisJSON = str
                        recording.labels = analysis.labels.joined(separator: ",")
                    }
                    recording.status = RecordingStatus.complete.rawValue
                } catch {
                    recording.status = RecordingStatus.failed.rawValue
                }

                do {
                    try await recordingStore.save(recording)
                } catch {
                    await MainActor.run { ToastManager.shared.show("Couldn't save analysis results", style: .error) }
                }
            }
        }
    }

    func toggleMute() {
        isMuted.toggle()
    }

    func toggleCamera() {
        if isCameraOn {
            cameraEngine.stop()
            videoSendTimer?.invalidate()
        } else {
            guard cameraEngine.start(onFrame: { _ in }) else {
                ToastManager.shared.show("Camera could not start — check camera permission and other apps using it.", style: .error)
                return
            }
            startVideoSending()
        }
        isCameraOn.toggle()
    }

    // MARK: - Callbacks

    private func setupCallbacks() async {
        await liveClient.setCallbacks(
            onHealthChange: { [weak self] health in
                Task { @MainActor [weak self] in
                    self?.connectionHealth = health
                }
            },
            onAudioData: { [weak self] data in
                guard let self else { return }
                // Schedule audio + update state on main thread to avoid racing with
                // AudioEngine methods called from @MainActor (setupPlayback, stopPlayback)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.audioEngine.scheduleAudioChunk(data)
                    self.isAISpeaking = true
                    self.aiAudioLevel = self.audioEngine.aiAudioLevel
                }
                Task { await self.recorder?.appendAudioData(data) }
            },
            onInputTranscript: { [weak self] text, isFinal in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if isFinal {
                        let finalText = self.currentUserSpeech.isEmpty ? text : self.currentUserSpeech
                        if !finalText.isEmpty {
                            self.transcriptEntries.append(LiveTranscriptEntry(
                                role: "user",
                                text: finalText,
                                timestamp: self.elapsedTime
                            ))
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
                        let finalText = self.currentAISpeech.isEmpty ? text : self.currentAISpeech
                        if !finalText.isEmpty {
                            self.transcriptEntries.append(LiveTranscriptEntry(
                                role: "model",
                                text: finalText,
                                timestamp: self.elapsedTime
                            ))
                        }
                        self.currentAISpeech = ""
                    } else {
                        self.currentAISpeech = text
                    }
                }
            },
            onTurnComplete: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isAISpeaking = false
                    if !self.currentAISpeech.isEmpty {
                        self.transcriptEntries.append(LiveTranscriptEntry(
                            role: "model",
                            text: self.currentAISpeech,
                            timestamp: self.elapsedTime
                        ))
                        self.currentAISpeech = ""
                    }
                }
            },
            onInterrupted: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.isAISpeaking = false
                    self?.audioEngine.resetPlaybackTiming()
                }
            },
            onError: { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.state == .active,
                          !self.isHandlingConnectionError else { return }
                    self.isHandlingConnectionError = true
                    await self.endSession()
                    self.state = .error(error.localizedDescription)
                    self.isHandlingConnectionError = false
                }
            }
        )
    }

    private static func placeholderSession(
        id: String,
        config: InterviewConfig,
        duration: TimeInterval,
        transcript: [TranscriptEntry],
        recordingPath: String?
    ) -> InterviewSession {
        let transcriptJSON = (try? String(
            data: JSONEncoder().encode(transcript),
            encoding: .utf8
        )) ?? "[]"

        return InterviewSession(
            id: id,
            date: ISO8601DateFormatter().string(from: Date()),
            durationSeconds: Int(duration),
            interviewType: config.type.rawValue,
            difficulty: config.difficulty.rawValue,
            language: config.language.rawValue,
            overallScore: 0,
            categoryScores: "[]",
            strengths: "[]",
            weaknesses: "[]",
            suggestedAnswers: "[]",
            summary: "Feedback pending",
            transcript: transcriptJSON,
            recordingPath: recordingPath,
            jobDescription: config.jobDescription,
            resumeContext: config.resumeContext,
            templateId: nil,
            applicationId: nil,
            aiProvider: "",
            aiModel: "",
            mode: config.mode.rawValue,
            updatedAt: nil
        )
    }

    // MARK: - Video Sending (2 FPS)

    private func startVideoSending() {
        let client = liveClient
        videoSendTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let jpegData = self.cameraEngine.captureJPEGFrame() {
                Task { await client.sendVideoFrame(jpegData: jpegData) }
                // Also record video frame
                if let pixelBuffer = self.cameraEngine.getLatestPixelBuffer() {
                    let box = UncheckedSendableBox(pixelBuffer)
                    Task { await self.recorder?.appendVideoFrame(box.value) }
                }
            }
        }
    }

    // MARK: - Proctoring

    private func startProctoring() {
        proctorTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let pixelBuffer = self.cameraEngine.getLatestPixelBuffer() {
                let box = UncheckedSendableBox(pixelBuffer)
                Task {
                    let alerts = await self.proctorEngine.analyzeFrame(box.value)
                    await MainActor.run {
                        self.proctorAlerts = alerts
                    }
                }
            }
        }
    }

    // MARK: - System Instruction

    private func buildSystemInstruction() -> String {
        """
        You are Sarah, a professional and experienced hiring manager. You are conducting a \(config.type.displayName.lowercased()) interview with a candidate right now.

        IMPORTANT: You MUST begin the conversation immediately by introducing yourself. Say something like: "Hi, I'm Sarah. Thanks for joining me today for this \(config.type.displayName.lowercased()) interview. Let me start with a quick question..."

        Job Description: \(config.jobDescription.isEmpty ? "General software engineering role" : String(config.jobDescription.prefix(2000)))
        Candidate Resume: \(config.resumeContext.isEmpty ? "Not provided" : String(config.resumeContext.prefix(2000)))
        Difficulty: \(config.difficulty.displayName)
        Language: \(config.language.rawValue)

        Guidelines:
        - Begin immediately with your introduction and first question. Do NOT wait for the candidate to speak first.
        - Ask ONE question at a time. Wait for the candidate to finish answering before continuing.
        - Keep your responses concise — 1-2 sentences when acknowledging, then ask the next question.
        - Be encouraging but professional. Give brief positive feedback before moving on.
        - If the candidate struggles, rephrase or offer a small hint.
        - For technical interviews, focus on problem-solving approach over exact syntax.
        - Adjust question difficulty based on the candidate's responses.
        - Conduct the entire interview in \(config.language.rawValue).
        """
    }

    // MARK: - Helpers

    private static func defaultProfile() -> UserProfile {
        UserProfile(
            firstName: "", lastName: "", email: "", phone: "",
            location: "", linkedinUrl: "", githubUrl: "", portfolioUrl: "",
            currentRole: "", experienceYears: 0, targetRoles: JSONStringArray(),
            skillsPrimary: JSONStringArray(), skillsSecondary: JSONStringArray(),
            idealJobDescription: "", resumePath: "", resumeText: "",
            minMatchScore: 50, remoteOnly: false, preferredLocations: JSONStringArray(),
            excludedCompanies: JSONStringArray(), favoriteCompanies: JSONStringArray(), commonAnswers: "{}",
            greenhouseSlugs: JSONStringArray(), leverSlugs: JSONStringArray(), customCareerPages: JSONStringArray(),
            searchQueries: JSONStringArray(), searchLocations: JSONStringArray(), searchDistanceMiles: 50,
            searchResultsPerQuery: 25, searchSalaryMin: 0,
            discoverIntervalHours: 6, scoreIntervalMinutes: 30, scheduleEnabled: false,
            maxApplicationsPerDay: 20, minDelaySeconds: 2, maxDelaySeconds: 10,
            workAuthorization: "us_citizen"
        )
    }

    /// Access the camera's preview layer for display in the UI.
    var cameraPreviewLayer: AVCaptureVideoPreviewLayer? {
        cameraEngine.previewLayer
    }

    /// Formatted elapsed time string.
    var elapsedTimeFormatted: String {
        let mins = Int(elapsedTime) / 60
        let secs = Int(elapsedTime) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
