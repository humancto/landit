import Foundation
import Speech
import AVFoundation

/// Lightweight speech-to-text service backed by `SFSpeechRecognizer` and
/// `AVAudioEngine`. Designed for short dictation sessions — the user taps
/// a mic, speaks a thought, taps again to stop, and the transcript is
/// delivered to a closure so the caller can splice it into a text buffer.
///
/// On-device recognition is preferred when supported (no network round-trip,
/// private by default). Falls back to server recognition when on-device
/// isn't available.
@MainActor @Observable
final class DictationService {
    static let shared = DictationService()

    enum State: Equatable {
        case idle
        case preparing
        case listening
        case error(String)
    }

    var state: State = .idle
    /// Live partial transcript while listening — UI can show this as grey
    /// preview text while the user is still speaking.
    var partialTranscript: String = ""
    /// Rolling audio level (0...1) so UI can draw a breathing ring.
    var audioLevel: Float = 0

    private let recognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var finalHandler: ((String) -> Void)?

    init() {
        self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    /// Ask the user once for mic + speech permission. Safe to call repeatedly.
    /// `nonisolated` because `SFSpeechRecognizer.requestAuthorization` and
    /// `AVCaptureDevice.requestAccess` deliver their callbacks on background
    /// queues. With strict Swift 6 isolation, resuming a continuation captured
    /// from a `@MainActor`-isolated method off-actor crashes in
    /// `_swift_task_checkIsolatedSwift`. Hopping out of MainActor first
    /// avoids that assertion.
    nonisolated func requestPermissions() async -> Bool {
        let speechOK: Bool = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
        guard speechOK else { return false }
        #if os(macOS)
        // macOS AVCaptureDevice-based mic permission
        let micOK: Bool = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                cont.resume(returning: granted)
            }
        }
        return micOK
        #else
        return true
        #endif
    }

    /// Start listening. `onFinal` is invoked once when the user stops recording
    /// with the final best-effort transcript.
    func start(onFinal: @escaping (String) -> Void) async {
        guard state != .listening && state != .preparing else { return }
        state = .preparing
        partialTranscript = ""
        finalHandler = onFinal

        guard let recognizer, recognizer.isAvailable else {
            state = .error("Speech recognition is unavailable on this Mac.")
            return
        }

        let granted = await requestPermissions()
        guard granted else {
            state = .error("Microphone or speech permission denied. Enable it in System Settings.")
            return
        }

        do {
            try beginRecognition(recognizer: recognizer)
            state = .listening
        } catch {
            state = .error("Couldn't start dictation: \(error.localizedDescription)")
            cleanup()
        }
    }

    /// Stop listening and deliver the final transcript via the closure passed
    /// to `start`.
    func stop() {
        guard state == .listening || state == .preparing else { return }
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        // Recognition task's final callback will deliver the transcript.
    }

    // MARK: - Private

    private func beginRecognition(recognizer: SFSpeechRecognizer) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(macOS 13.0, *), recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let format = input.outputFormat(forBus: 0)
        // IMPORTANT: Do NOT capture `self` (a @MainActor type) in this
        // closure — it runs on the audio I/O thread and Swift 6 strict
        // concurrency will crash with dispatch_assert_queue_fail if a
        // @MainActor-isolated reference is touched off-main.
        // Instead, capture only the request (Sendable) and a weak
        // back-pointer for the level update that hops to MainActor.
        let levelSink = AudioLevelSink(service: self)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            // Compute a quick peak level for the animated mic ring.
            guard let channel = buffer.floatChannelData?[0] else { return }
            let frameCount = Int(buffer.frameLength)
            var peak: Float = 0
            for i in 0..<frameCount {
                let sample = abs(channel[i])
                if sample > peak { peak = sample }
            }
            let normalized = min(1.0, peak * 6.0)
            levelSink.send(normalized)
        }

        engine.prepare()
        try engine.start()

        self.audioEngine = engine
        self.recognitionRequest = request
        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    self.partialTranscript = result.bestTranscription.formattedString
                    if result.isFinal {
                        let final = result.bestTranscription.formattedString
                        self.finalHandler?(final)
                        self.cleanup()
                    }
                }
                if let error {
                    // If there's a partial transcript already, still deliver it.
                    if !self.partialTranscript.isEmpty {
                        self.finalHandler?(self.partialTranscript)
                    }
                    self.state = .error(error.localizedDescription)
                    self.cleanup()
                }
            }
        }
    }

    private func cleanup() {
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        audioLevel = 0
        if case .error = state { /* keep error until UI dismisses */ }
        else { state = .idle }
        finalHandler = nil
    }
}

// MARK: - Audio Level Sink

/// A non-isolated trampoline that safely hops audio-level updates from the
/// realtime audio thread to MainActor. We can't capture `DictationService`
/// (a @MainActor type) directly in the `installTap` closure because Swift 6
/// strict concurrency crashes with `dispatch_assert_queue_fail` when the
/// audio thread touches a @MainActor-isolated reference.
private final class AudioLevelSink: Sendable {
    // `nonisolated(unsafe)` is safe here: we only ever READ the weak ref
    // inside `send()`, which immediately hops to MainActor before touching
    // the service. The ref itself is set once at init and never mutated.
    nonisolated(unsafe) private weak var service: DictationService?

    init(service: DictationService) {
        self.service = service
    }

    nonisolated func send(_ level: Float) {
        Task { @MainActor [weak service] in
            service?.audioLevel = level
        }
    }
}
