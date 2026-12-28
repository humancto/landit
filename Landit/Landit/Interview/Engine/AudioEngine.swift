import AVFoundation

/// Real-time audio capture and streaming playback engine.
///
/// Uses `@unchecked Sendable` because actor isolation is incompatible with
/// real-time audio I/O threads (no allocation, no blocking, no suspension).
///
/// Thread safety model:
/// - **Capture control** (`startCapture`, `stopCapture`): main thread only
/// - **Audio tap callback** (`@Sendable`; captures only `self`, which is `Sendable`, and the
///   `@Sendable` `onAudioBuffer`): real-time audio I/O thread — calls `convertToPCM16At16kHz`
///   and `updateLevel`. The `converter` is protected by `converterLock`.
/// - **Playback** (`setupPlayback`, `scheduleAudioChunk`, `stopPlayback`): @MainActor only
///   (enforced by callers after PR #29)
/// - **Observable state** (`audioLevel`, `aiAudioLevel`): written via `DispatchQueue.main.async`
@Observable
final class AudioEngine: @unchecked Sendable {
    // Capture
    private var captureEngine: AVAudioEngine?
    private var inputNode: AVAudioInputNode?
    var isRecording = false
    var audioLevel: Float = 0

    // Playback (persistent for streaming — @MainActor-confined by callers)
    private var playbackEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var nextPlayTime: AVAudioTime?
    private let playbackFormat: AVAudioFormat = {
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: true) else {
            preconditionFailure("Failed to create playback audio format — audio hardware unavailable")
        }
        return fmt
    }()
    var aiAudioLevel: Float = 0
    var isPlaybackActive = false

    // Resampling — converter accessed from audio I/O thread (convertToPCM16At16kHz)
    // and main thread (stopCapture nils it). Protected by converterLock.
    private let converterLock = NSLock()
    private var converter: AVAudioConverter?
    private let targetSendFormat: AVAudioFormat = {
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true) else {
            preconditionFailure("Failed to create send audio format — audio hardware unavailable")
        }
        return fmt
    }()

    // MARK: - Capture

    func startCapture(onAudioBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable [weak self] buffer, _ in
            self?.updateLevel(buffer: buffer)
            onAudioBuffer(buffer)
        }

        try engine.start()
        self.captureEngine = engine
        self.inputNode = input
        isRecording = true
    }

    func stopCapture() {
        inputNode?.removeTap(onBus: 0)
        captureEngine?.stop()
        captureEngine = nil
        inputNode = nil
        isRecording = false
        audioLevel = 0
        converterLock.withLock { converter = nil }
    }

    // MARK: - PCM16 Conversion for Gemini Live API

    /// Converts an audio buffer from the mic's native format to PCM16 mono @ 16kHz.
    /// Called from the audio I/O thread — must be fast. Converter access is lock-protected.
    func convertToPCM16At16kHz(_ buffer: AVAudioPCMBuffer) -> Data? {
        // Lazily create or replace converter under lock
        let conv: AVAudioConverter? = converterLock.withLock {
            if converter == nil || converter?.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: targetSendFormat)
            }
            return converter
        }
        guard let conv else { return nil }

        let ratio = 16000.0 / buffer.format.sampleRate
        let outputFrameCount = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
        guard outputFrameCount > 0,
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetSendFormat, frameCapacity: outputFrameCount) else { return nil }

        // Note: `conv` is used outside `converterLock`. The tap callback is
        // serial, so concurrent use of one converter is unlikely in practice,
        // but not structurally prevented (pre-existing; see KIN-39 PR).
        if conv.convertSingleBuffer(buffer, into: outputBuffer) != nil { return nil }

        let byteCount = Int(outputBuffer.frameLength) * 2 // 16-bit = 2 bytes per frame
        guard byteCount > 0, let channelData = outputBuffer.int16ChannelData?[0] else { return nil }
        return Data(bytes: channelData, count: byteCount)
    }

    // MARK: - Persistent Streaming Playback

    /// Sets up a persistent playback engine for streaming AI audio chunks.
    func setupPlayback() {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: playbackFormat)

        do {
            try engine.start()
            node.play()
            playbackEngine = engine
            playerNode = node
            nextPlayTime = nil
            isPlaybackActive = true
        } catch {
            Task { @MainActor in
                ToastManager.shared.show("Audio playback couldn't start — you may not hear AI responses", style: .warning)
            }
        }
    }

    /// Schedules a PCM16 audio chunk for playback with drift correction.
    /// Audio data is raw PCM16 @ 24kHz mono, little-endian.
    func scheduleAudioChunk(_ data: Data, sampleRate: Double = 24000) {
        guard let playerNode, let playbackEngine, playbackEngine.isRunning else { return }

        let frameCount = UInt32(data.count / 2)
        guard frameCount > 0,
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: frameCount) else { return }
        pcmBuffer.frameLength = frameCount

        // Convert Int16 → Float32
        data.withUnsafeBytes { raw in
            let int16Ptr = raw.bindMemory(to: Int16.self)
            guard let floatChannel = pcmBuffer.floatChannelData?[0] else { return }
            for i in 0..<Int(frameCount) {
                floatChannel[i] = Float(int16Ptr[i]) / 32768.0
            }
        }

        // Update AI audio level from this chunk
        updateAILevel(buffer: pcmBuffer)

        // Drift correction (matching interview-buddy logic)
        if let nodeTime = playerNode.lastRenderTime,
           let playerTime = playerNode.playerTime(forNodeTime: nodeTime) {
            let currentSample = playerTime.sampleTime

            if let next = nextPlayTime {
                if next.sampleTime < currentSample {
                    // Fell behind — reset with 20ms buffer
                    let offsetSamples = AVAudioFramePosition(sampleRate * 0.02)
                    nextPlayTime = AVAudioTime(sampleTime: currentSample + offsetSamples, atRate: sampleRate)
                }
            } else {
                // First chunk — start with small offset
                let offsetSamples = AVAudioFramePosition(sampleRate * 0.02)
                nextPlayTime = AVAudioTime(sampleTime: currentSample + offsetSamples, atRate: sampleRate)
            }
        }

        playerNode.scheduleBuffer(pcmBuffer, at: nextPlayTime, completionHandler: nil)

        // Advance nextPlayTime by this chunk's duration
        let duration = AVAudioFramePosition(frameCount)
        let currentNext = nextPlayTime?.sampleTime ?? 0
        nextPlayTime = AVAudioTime(sampleTime: currentNext + duration, atRate: sampleRate)
    }

    /// Resets playback timing — called on barge-in/interrupt from Gemini.
    func resetPlaybackTiming() {
        playerNode?.stop()
        playerNode?.play()
        nextPlayTime = nil
        aiAudioLevel = 0
    }

    func stopPlayback() {
        playerNode?.stop()
        playbackEngine?.stop()
        playbackEngine = nil
        playerNode = nil
        nextPlayTime = nil
        isPlaybackActive = false
        aiAudioLevel = 0
    }

    // MARK: - Legacy single-shot playback (kept for compatibility)

    func playAudioData(_ data: Data, sampleRate: Double = 24000) {
        guard let audioFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: true
        ) else { return }

        let frameCount = UInt32(data.count / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount

        data.withUnsafeBytes { rawBytes in
            if let baseAddress = rawBytes.baseAddress {
                buffer.int16ChannelData?[0].update(from: baseAddress.assumingMemoryBound(to: Int16.self), count: Int(frameCount))
            }
        }

        let node = AVAudioPlayerNode()
        let engine = AVAudioEngine()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: audioFormat)
        try? engine.start()
        node.play()
        node.scheduleBuffer(buffer, completionHandler: nil)
    }

    // MARK: - Level Tracking

    private func updateLevel(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<frameLength {
            sum += abs(channelData[i])
        }
        let avg = sum / Float(max(frameLength, 1))
        DispatchQueue.main.async { [weak self] in
            self?.audioLevel = avg
        }
    }

    private func updateAILevel(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<frameLength {
            sum += channelData[i] * channelData[i]
        }
        let rms = sqrt(sum / Float(max(frameLength, 1)))
        DispatchQueue.main.async { [weak self] in
            self?.aiAudioLevel = min(rms * 5, 1.0)
        }
    }
}
