import AVFoundation
import Foundation
import os

/// Records interview audio by writing PCM buffers to an AAC file.
/// Instead of using AVAudioRecorder (which conflicts with AudioEngine's mic tap),
/// this accepts raw PCM buffers and writes them through AVAudioFile.
///
/// Uses a lock instead of actor isolation so `writeBuffer` can be called
/// synchronously from the AudioEngine's real-time tap callback without
/// crossing actor boundaries (AVAudioPCMBuffer is not Sendable).
final class AudioRecorder: @unchecked Sendable {
    // MARK: - State

    private let lock = NSLock()
    private var audioFile: AVAudioFile?
    private var outputURL: URL?
    private var startDate: Date?
    private var frameCount: AVAudioFramePosition = 0
    private var quality: AudioQuality = .standard

    private let logger = Logger(subsystem: "com.landit.app", category: "AudioRecorder")

    // MARK: - Directory

    private static var recordingsDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("Landit/recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Public API

    /// Prepares for recording to `~/Library/Application Support/Landit/recordings/{sessionId}.m4a`.
    /// Call `writeBuffer(_:)` from the AudioEngine's tap callback to feed audio data.
    @discardableResult
    func startRecording(sessionId: String, quality: AudioQuality = .standard) throws -> URL {
        lock.lock()
        defer { lock.unlock() }

        // Tear down any existing session first
        if audioFile != nil {
            _stopRecorder()
        }

        let url = Self.recordingsDirectory.appendingPathComponent("\(sessionId).m4a")
        // Remove stale file so we don't append/corrupt
        try? FileManager.default.removeItem(at: url)

        outputURL = url
        startDate = Date()
        frameCount = 0
        self.quality = quality
        audioFile = nil

        logger.info("AudioRecorder: prepared → \(url.lastPathComponent)")
        return url
    }

    /// Writes a PCM buffer (from AudioEngine's mic tap) to the recording file.
    /// Called directly from the audio tap callback — must be fast and synchronous.
    func writeBuffer(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }

        guard outputURL != nil else { return }

        // Create file on first buffer (now we know the input format)
        if audioFile == nil {
            guard let url = outputURL else { return }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                // AVAudioFile.write requires the input format to match the
                // file format; preserve the hardware sample rate here and
                // apply the user's quality preference through bitrate/codec
                // quality instead of causing format-mismatch write failures.
                AVSampleRateKey: buffer.format.sampleRate,
                AVNumberOfChannelsKey: buffer.format.channelCount,
                AVEncoderBitRateKey: self.quality.bitRate,
                AVEncoderAudioQualityKey: self.quality == .high ? AVAudioQuality.high.rawValue : AVAudioQuality.medium.rawValue,
            ]
            do {
                audioFile = try AVAudioFile(forWriting: url, settings: settings)
            } catch {
                logger.error("AudioRecorder: failed to create file: \(error)")
                return
            }
        }

        do {
            try audioFile?.write(from: buffer)
            frameCount += AVAudioFramePosition(buffer.frameLength)
        } catch {
            // Don't spam logs — this is called at high frequency
        }
    }

    /// Stops recording and returns the file URL and duration.
    /// Returns nil if no recording was in progress or the file is empty.
    func stopRecording() -> (url: URL, duration: TimeInterval, fileSize: Int64)? {
        lock.lock()
        let elapsed = startDate.map { Date().timeIntervalSince($0) } ?? 0
        let savedFrameCount = frameCount
        _stopRecorder()
        let url = outputURL
        outputURL = nil
        startDate = nil
        lock.unlock()

        guard let savedURL = url else { return nil }

        // Verify the file exists and has content
        let attrs = try? FileManager.default.attributesOfItem(atPath: savedURL.path)
        let fileSize = attrs?[.size] as? Int64 ?? 0

        guard fileSize > 0 else {
            logger.warning("AudioRecorder: stopped but output file is empty")
            try? FileManager.default.removeItem(at: savedURL)
            return nil
        }

        logger.info("AudioRecorder: stopped — \(elapsed, format: .fixed(precision: 1))s, \(fileSize) bytes, \(savedFrameCount) frames")
        return (savedURL, elapsed, fileSize)
    }

    /// Whether a recording is currently in progress.
    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return outputURL != nil
    }

    // MARK: - Private (must hold lock)

    private func _stopRecorder() {
        audioFile = nil
        frameCount = 0
    }
}
