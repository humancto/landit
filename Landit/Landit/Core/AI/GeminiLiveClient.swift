import Foundation
import os.log

private let geminiLog = Logger(subsystem: "com.landit.app", category: "GeminiLive")

/// Real-time bidirectional WebSocket client for Gemini Live API.
/// Handles audio/video streaming with connection health monitoring.
///
/// This is a Swift `actor` — all mutable state is actor-isolated and
/// runs on a background executor (NOT main thread). This keeps base64
/// encoding, JSON parsing, and WebSocket I/O off the main thread.
///
/// Observable state (`connectionState`, `connectionHealth`) is pushed
/// to consumers via `@Sendable` callbacks, which consumers wrap with
/// `Task { @MainActor in ... }` to update their UI state.
actor GeminiLiveClient {

    enum ConnectionState: Sendable, Equatable {
        case disconnected
        case connecting
        case setupSent
        case ready
        case error(String)
    }

    enum ConnectionHealth: String, Sendable {
        case good, fair, poor
    }

    // MARK: - State

    private(set) var connectionState: ConnectionState = .disconnected
    private(set) var connectionHealth: ConnectionHealth = .good

    // MARK: - Callbacks (@Sendable — safe to invoke from actor)

    var onStateChange: (@Sendable (ConnectionState) -> Void)?
    var onHealthChange: (@Sendable (ConnectionHealth) -> Void)?
    var onAudioData: (@Sendable (Data) -> Void)?
    var onInputTranscript: (@Sendable (_ text: String, _ isFinal: Bool) -> Void)?
    var onOutputTranscript: (@Sendable (_ text: String, _ isFinal: Bool) -> Void)?
    var onTurnComplete: (@Sendable () -> Void)?
    var onInterrupted: (@Sendable () -> Void)?
    var onError: (@Sendable (Error) -> Void)?

    // MARK: - Private

    private let apiKey: String
    private var webSocket: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var receiveTask: Task<Void, Never>?
    private var healthTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var sendContinuation: AsyncStream<String>.Continuation?
    private var connectionId: Int = 0
    private var lastAudioSentAt: Date?
    private var lastAudioReceivedAt: Date?

    private static let endpoint = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    deinit {
        receiveTask?.cancel()
        healthTask?.cancel()
        sendTask?.cancel()
        sendContinuation?.finish()
    }

    // MARK: - Public API

    static func handshakeRequest(apiKey: String) throws -> URLRequest {
        guard let url = URL(string: endpoint) else { throw GeminiLiveError.invalidURL }
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    func connect(systemInstruction: String) async throws {
        disconnect()
        connectionId += 1
        let currentId = connectionId

        setConnectionState(.connecting)

        let request = try Self.handshakeRequest(apiKey: apiKey)
        let session = CredentialSession.make()
        let ws = session.webSocketTask(with: request)
        self.urlSession = session
        self.webSocket = ws
        ws.resume()

        // Send setup message
        let setup = buildSetupMessage(systemInstruction: systemInstruction)
        let setupData = try JSONSerialization.data(withJSONObject: setup)
        let setupString = String(data: setupData, encoding: .utf8)!
        geminiLog.info("Sending live interview setup")
        try await ws.send(.string(setupString))
        setConnectionState(.setupSent)
        geminiLog.info("Setup sent, waiting for setupComplete...")

        // Start FIFO send channel
        startSendLoop(ws: ws)

        // Start receive loop
        receiveTask = Task { [weak self] in
            await self?.receiveLoop(id: currentId)
        }

        // Start health monitor
        healthTask = Task { [weak self] in
            await self?.healthMonitorLoop(id: currentId)
        }
    }

    func disconnect() {
        connectionId += 1 // invalidate current connection
        receiveTask?.cancel()
        healthTask?.cancel()
        sendTask?.cancel()
        sendContinuation?.finish()
        receiveTask = nil
        healthTask = nil
        sendTask = nil
        sendContinuation = nil
        webSocket?.cancel(with: .goingAway, reason: nil)
        webSocket = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        setConnectionState(.disconnected)
        lastAudioSentAt = nil
        lastAudioReceivedAt = nil
    }

    func sendAudio(pcm16Data: Data) {
        guard connectionState == .ready else { return }
        lastAudioSentAt = Date()
        let base64 = pcm16Data.base64EncodedString()
        let message: [String: Any] = [
            "realtimeInput": [
                "audio": [
                    "mimeType": "audio/pcm;rate=16000",
                    "data": base64
                ] as [String: Any]
            ] as [String: Any]
        ]
        sendJSON(message)
    }

    /// Sends a text message via realtimeInput to trigger the AI to respond.
    func sendText(_ text: String) {
        guard connectionState == .ready else { return }
        let message: [String: Any] = [
            "realtimeInput": [
                "text": text
            ] as [String: Any]
        ]
        sendJSON(message)
    }

    func sendVideoFrame(jpegData: Data) {
        guard connectionState == .ready else { return }
        let base64 = jpegData.base64EncodedString()
        let message: [String: Any] = [
            "realtimeInput": [
                "video": [
                    "mimeType": "image/jpeg",
                    "data": base64
                ] as [String: Any]
            ] as [String: Any]
        ]
        sendJSON(message)
    }

    // MARK: - State Updates

    private func setConnectionState(_ newState: ConnectionState) {
        connectionState = newState
        onStateChange?(newState)
    }

    private func setConnectionHealth(_ newHealth: ConnectionHealth) {
        connectionHealth = newHealth
        onHealthChange?(newHealth)
    }

    // MARK: - Bulk Callback Setup

    func setCallbacks(
        onStateChange: (@Sendable (ConnectionState) -> Void)? = nil,
        onHealthChange: (@Sendable (ConnectionHealth) -> Void)? = nil,
        onAudioData: (@Sendable (Data) -> Void)? = nil,
        onInputTranscript: (@Sendable (_ text: String, _ isFinal: Bool) -> Void)? = nil,
        onOutputTranscript: (@Sendable (_ text: String, _ isFinal: Bool) -> Void)? = nil,
        onTurnComplete: (@Sendable () -> Void)? = nil,
        onInterrupted: (@Sendable () -> Void)? = nil,
        onError: (@Sendable (Error) -> Void)? = nil
    ) {
        self.onStateChange = onStateChange
        self.onHealthChange = onHealthChange
        self.onAudioData = onAudioData
        self.onInputTranscript = onInputTranscript
        self.onOutputTranscript = onOutputTranscript
        self.onTurnComplete = onTurnComplete
        self.onInterrupted = onInterrupted
        self.onError = onError
    }

    // MARK: - Setup

    private func buildSetupMessage(systemInstruction: String) -> [String: Any] {
        [
            "setup": [
                "model": "models/gemini-3.1-flash-live-preview",
                "generationConfig": [
                    "responseModalities": ["AUDIO"],
                    "speechConfig": [
                        "voiceConfig": [
                            "prebuiltVoiceConfig": [
                                "voiceName": "Kore"
                            ]
                        ]
                    ]
                ] as [String: Any],
                "systemInstruction": [
                    "role": "user",
                    "parts": [["text": systemInstruction]]
                ] as [String: Any],
                "outputAudioTranscription": [:] as [String: Any],
                "inputAudioTranscription": [:] as [String: Any],
            ] as [String: Any]
        ]
    }

    // MARK: - FIFO Send Channel

    private func startSendLoop(ws: URLSessionWebSocketTask) {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        self.sendContinuation = continuation
        sendTask = Task { [weak self] in
            for await message in stream {
                do {
                    try await ws.send(.string(message))
                } catch {
                    await self?.handleSendError(error)
                }
            }
        }
    }

    private func handleSendError(_ error: Error) {
        onError?(error)
    }

    private func sendJSON(_ json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let str = String(data: data, encoding: .utf8) else { return }
        sendContinuation?.yield(str)
    }

    // MARK: - Receive Loop

    private func receiveLoop(id: Int) async {
        guard let ws = webSocket else { return }

        while !Task.isCancelled && connectionId == id {
            do {
                let message = try await ws.receive()
                guard connectionId == id else { return }

                switch message {
                case .data(let data):
                    handleMessage(data)
                case .string(let text):
                    if let data = text.data(using: .utf8) {
                        handleMessage(data)
                    }
                @unknown default:
                    break
                }
            } catch {
                guard connectionId == id else { return }
                geminiLog.error("Receive error (code \((error as NSError).code))")
                setConnectionState(.error(error.localizedDescription))
                onError?(error)
                return
            }
        }
    }

    private func handleMessage(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            geminiLog.error("Failed to parse an interview message")
            return
        }

        // Setup complete
        if json["setupComplete"] != nil {
            geminiLog.info("Setup complete received!")
            setConnectionState(.ready)
            return
        }

        // Server content
        guard let serverContent = json["serverContent"] as? [String: Any] else { return }

        // Interrupted (barge-in)
        if serverContent["interrupted"] as? Bool == true {
            onInterrupted?()
            return
        }

        // Turn complete
        if serverContent["turnComplete"] as? Bool == true {
            onTurnComplete?()
            return
        }

        // Model turn with audio/transcription
        if let modelTurn = serverContent["modelTurn"] as? [String: Any],
           let parts = modelTurn["parts"] as? [[String: Any]] {
            for part in parts {
                if let inlineData = part["inlineData"] as? [String: Any],
                   let base64Str = inlineData["data"] as? String,
                   let audioData = Data(base64Encoded: base64Str) {
                    lastAudioReceivedAt = Date()
                    onAudioData?(audioData)
                }
            }
        }

        // Output transcription (AI speech)
        if let outputTranscription = serverContent["outputTranscription"] as? [String: Any] {
            let isFinal = outputTranscription["finished"] as? Bool ?? false
            // Direct text field (SDK format)
            if let text = outputTranscription["text"] as? String {
                onOutputTranscript?(text, isFinal)
            }
            // Parts array format (fallback)
            else if let parts = outputTranscription["parts"] as? [[String: Any]] {
                for part in parts {
                    if let text = part["text"] as? String {
                        onOutputTranscript?(text, isFinal)
                    }
                }
            }
        }

        // Input transcription (user speech)
        if let inputTranscription = serverContent["inputTranscription"] as? [String: Any] {
            let isFinal = inputTranscription["finished"] as? Bool ?? false
            // Direct text field (SDK format)
            if let text = inputTranscription["text"] as? String {
                onInputTranscript?(text, isFinal)
            }
            // Parts array format (fallback)
            else if let parts = inputTranscription["parts"] as? [[String: Any]] {
                for part in parts {
                    if let text = part["text"] as? String {
                        onInputTranscript?(text, isFinal)
                    }
                }
            }
        }
    }

    // MARK: - Health Monitor

    private func healthMonitorLoop(id: Int) async {
        while !Task.isCancelled && connectionId == id {
            try? await Task.sleep(for: .seconds(1))
            guard connectionId == id else { return }

            if let sent = lastAudioSentAt, let received = lastAudioReceivedAt {
                let delta = received.timeIntervalSince(sent) * 1000
                let newHealth: ConnectionHealth = delta < 500 ? .good : delta < 1500 ? .fair : .poor
                if newHealth != connectionHealth {
                    setConnectionHealth(newHealth)
                }
            }
        }
    }
}

// MARK: - Errors

enum GeminiLiveError: Error, LocalizedError {
    case invalidURL
    case connectionFailed(String)
    case setupFailed
    case notConnected

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid Gemini Live API URL"
        case .connectionFailed(let msg): return "Connection failed: \(msg)"
        case .setupFailed: return "Session setup failed"
        case .notConnected: return "Not connected to Gemini Live API"
        }
    }
}
