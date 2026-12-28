import AVFoundation
import CoreMedia
import os

/// Records video+audio to .mov files using AVAssetWriter.
/// Supports pause/resume and multiple recording modes.
/// Note: stop() blocks until finishWriting completes — no cancellation support by design.
actor VideoRecorderEngine {
    enum State: Sendable { case idle, recording, paused, finishing }

    private let logger = Logger(subsystem: "com.landit.app", category: "VideoRecorderEngine")
    private let clock = CMClockGetHostTimeClock()

    // Writer pipeline
    private var assetWriter: AVAssetWriter?
    private var audioInput: AVAssetWriterInput?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?

    // State
    private(set) var state: State = .idle
    private var mode: VideoRecordingMode = .cameraOnly
    private var recordingId: String?
    private var startTime: CMTime?
    private var pauseOffset: CMTime = .zero
    private var pauseStartTime: CMTime?
    private var outputURL: URL?
    private var lastVideoTimestamp: CMTime = .zero
    private var lastAudioTimestamp: CMTime = .zero

    // Audio conversion — lazily created to match hardware format
    private var audioConverter: AVAudioConverter?
    private let targetAudioFormat: AVAudioFormat = {
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: true) else {
            preconditionFailure("Failed to create target audio format — audio hardware unavailable")
        }
        return fmt
    }()

    // MARK: - Video settings by mode

    private static func videoSettings(for mode: VideoRecordingMode, quality: VideoQuality) -> [String: Any] {
        switch mode {
        case .cameraOnly:
            // Camera quality follows user preference
            return [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: quality.width,
                AVVideoHeightKey: quality.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: quality.bitRate,
                    AVVideoMaxKeyFrameIntervalKey: 30,
                ] as [String: Any],
            ]
        case .screenOnly, .screenCamera:
            // Screen modes always 1080p (captures at screen resolution)
            return [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 1920,
                AVVideoHeightKey: 1080,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 4_000_000,
                    AVVideoMaxKeyFrameIntervalKey: 30,
                ] as [String: Any],
            ]
        }
    }

    // Audio output: AAC, 48kHz mono — input is resampled to match
    nonisolated(unsafe) private static let audioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 48000,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 128000,
    ]

    // MARK: - Recordings directory

    private static var recordingsVideoDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("Landit/recordings/video", isDirectory: true)
    }

    private let outputDirectory: URL?

    init(outputDirectory: URL? = nil) {
        self.outputDirectory = outputDirectory
    }

    // MARK: - Start

    /// Starts recording. Returns the output file URL.
    /// - Parameters:
    ///   - mode: The recording mode (cameraOnly, screenOnly, screenCamera)
    ///   - recordingId: A UUID string used as the filename
    /// - Throws: If recordingId is not a valid UUID or AVAssetWriter fails to initialize
    func start(mode: VideoRecordingMode, recordingId: String, quality: VideoQuality = .hd720) throws -> URL {
        guard UUID(uuidString: recordingId) != nil else {
            throw VideoRecorderError.invalidRecordingId(recordingId)
        }
        guard state == .idle else {
            throw VideoRecorderError.invalidState("Cannot start: currently \(state)")
        }

        // Ensure directory exists
        if let outputDirectory {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        } else {
            VideoRecordingStore.prepareDirectories()
        }

        self.mode = mode
        self.recordingId = recordingId
        let url = (outputDirectory ?? Self.recordingsVideoDirectory).appendingPathComponent("\(recordingId).mov")
        outputURL = url

        // Remove existing file
        try? FileManager.default.removeItem(at: url)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        // Audio input (AAC, 48kHz mono)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings)
        audio.expectsMediaDataInRealTime = true
        guard writer.canAdd(audio) else {
            throw VideoRecorderError.writerFailed("audio input is not supported")
        }
        writer.add(audio)
        audioInput = audio

        // Video input (H.264)
        let videoSettings = Self.videoSettings(for: mode, quality: quality)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else {
            throw VideoRecorderError.writerFailed("video input is not supported")
        }
        writer.add(video)
        videoInput = video

        // Pixel buffer adaptor — nil attributes lets AVAssetWriter handle format conversion
        pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video,
            sourcePixelBufferAttributes: nil
        )

        guard writer.startWriting() else {
            throw VideoRecorderError.writerFailed(writer.error?.localizedDescription ?? "asset writer failed")
        }
        writer.startSession(atSourceTime: .zero)
        guard writer.status == .writing else {
            throw VideoRecorderError.writerFailed(writer.error?.localizedDescription ?? "asset writer did not enter writing state")
        }

        assetWriter = writer
        startTime = CMClockGetTime(clock)
        pauseOffset = .zero
        pauseStartTime = nil
        lastVideoTimestamp = .zero
        lastAudioTimestamp = .zero
        audioConverter = nil
        state = .recording

        logger.info("Started recording: mode=\(mode.rawValue), id=\(recordingId)")
        return url
    }

    // MARK: - Append Video

    /// Appends a video frame. Dropped silently if paused or writer not ready.
    func appendVideoFrame(_ pixelBuffer: CVPixelBuffer, timestamp: CMTime? = nil) {
        guard state == .recording else { return }
        guard let videoInput, videoInput.isReadyForMoreMediaData else {
            logger.debug("Video input not ready, dropping frame")
            return
        }
        guard let startTime else { return }

        let captureTime = timestamp ?? CMClockGetTime(clock)
        let elapsed = CMTimeSubtract(captureTime, startTime)
        let adjusted = CMTimeSubtract(elapsed, pauseOffset)

        // Monotonicity: skip if timestamp doesn't advance
        guard CMTimeCompare(adjusted, lastVideoTimestamp) > 0 else { return }
        lastVideoTimestamp = adjusted

        pixelBufferAdaptor?.append(pixelBuffer, withPresentationTime: adjusted)
    }

    // MARK: - Append Audio

    /// Appends an audio buffer from AudioEngine.
    /// Resamples to 48kHz mono to match AVAssetWriter output settings, then copies data
    /// into a CM-owned block buffer to avoid pointer lifetime issues.
    func appendAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard state == .recording else { return }
        guard let audioInput, audioInput.isReadyForMoreMediaData else {
            logger.debug("Audio input not ready, dropping buffer")
            return
        }
        guard let startTime else { return }
        guard buffer.frameLength > 0 else { return }

        let captureTime = CMClockGetTime(clock)
        let elapsed = CMTimeSubtract(captureTime, startTime)
        let adjusted = CMTimeSubtract(elapsed, pauseOffset)

        // Monotonicity: skip if timestamp doesn't advance
        guard CMTimeCompare(adjusted, lastAudioTimestamp) > 0 else { return }
        lastAudioTimestamp = adjusted

        // Resample to 48kHz mono if needed (S3: match output settings)
        let processedBuffer: AVAudioPCMBuffer
        if buffer.format.sampleRate == 48000 && buffer.format.channelCount == 1 {
            processedBuffer = buffer
        } else {
            guard let resampled = resampleAudio(buffer) else { return }
            processedBuffer = resampled
        }

        // Get interleaved audio data
        let frameCount = Int(processedBuffer.frameLength)
        let audioBufferData = processedBuffer.audioBufferList.pointee.mBuffers
        let dataSize = Int(audioBufferData.mDataByteSize)
        guard dataSize > 0, let dataPointer = audioBufferData.mData else { return }

        // Create format description matching our 48kHz mono output
        let formatDesc = targetAudioFormat.formatDescription

        // Create CM-owned block buffer and copy data in (S1: no dangling pointers)
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: dataSize,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: dataSize,
            flags: 0,
            blockBufferOut: &blockBuffer
        )

        guard status == noErr, let block = blockBuffer else {
            logger.warning("Failed to create block buffer: \(status)")
            return
        }

        // Copy audio data into the CM-owned block
        status = CMBlockBufferReplaceDataBytes(with: dataPointer, blockBuffer: block, offsetIntoDestination: 0, dataLength: dataSize)
        guard status == noErr else {
            logger.warning("Failed to copy audio data: \(status)")
            return
        }

        var sampleBuffer: CMSampleBuffer?
        // Int32 truncation of sampleRate is safe for all real sample rates (<= 192kHz)
        var timing = CMSampleTimingInfo(
            duration: CMTimeMake(value: Int64(frameCount), timescale: 48000),
            presentationTimeStamp: adjusted,
            decodeTimeStamp: .invalid
        )

        status = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )

        guard status == noErr, let sb = sampleBuffer else {
            logger.warning("Failed to create sample buffer: \(status)")
            return
        }

        audioInput.append(sb)
    }

    // MARK: - Audio Resampling

    /// Resamples audio to 48kHz mono to match AVAssetWriter output settings.
    private func resampleAudio(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if audioConverter == nil || audioConverter?.inputFormat != buffer.format {
            audioConverter = AVAudioConverter(from: buffer.format, to: targetAudioFormat)
        }
        guard let converter = audioConverter else { return nil }

        let ratio = 48000.0 / buffer.format.sampleRate
        let outputFrameCount = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
        guard outputFrameCount > 0 else { return nil }

        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetAudioFormat, frameCapacity: outputFrameCount) else {
            return nil
        }

        if converter.convertSingleBuffer(buffer, into: outputBuffer) != nil { return nil }
        return outputBuffer.frameLength > 0 ? outputBuffer : nil
    }

    // MARK: - Pause / Resume

    func pause() {
        guard state == .recording else { return }
        pauseStartTime = CMClockGetTime(clock)
        state = .paused
        logger.info("Recording paused: id=\(self.recordingId ?? "unknown")")
    }

    func resume() {
        guard state == .paused, let pauseStart = pauseStartTime else { return }
        let pauseDuration = CMTimeSubtract(CMClockGetTime(clock), pauseStart)
        pauseOffset = CMTimeAdd(pauseOffset, pauseDuration)
        pauseStartTime = nil
        state = .recording
        logger.info("Recording resumed: id=\(self.recordingId ?? "unknown"), pause offset=\(CMTimeGetSeconds(self.pauseOffset))s")
    }

    // MARK: - Stop

    /// Stops recording and returns the file URL, duration, and file size.
    /// Returns nil if not recording or if writing failed.
    /// Note: blocks until AVAssetWriter.finishWriting completes (no cancellation).
    func stop() async -> (url: URL, duration: Double, fileSize: Int64)? {
        guard state == .recording || state == .paused else { return nil }
        guard let writer = assetWriter, let startTime else { return nil }

        state = .finishing

        // If paused, account for final pause duration
        if let pauseStart = pauseStartTime {
            let pauseDuration = CMTimeSubtract(CMClockGetTime(clock), pauseStart)
            pauseOffset = CMTimeAdd(pauseOffset, pauseDuration)
            pauseStartTime = nil
        }

        // Calculate duration excluding pauses
        let totalElapsed = CMTimeSubtract(CMClockGetTime(clock), startTime)
        let activeDuration = CMTimeSubtract(totalElapsed, pauseOffset)
        let durationSeconds = CMTimeGetSeconds(activeDuration)

        audioInput?.markAsFinished()
        videoInput?.markAsFinished()

        // Capture error before cleanup in case writer fails
        let writerRef = writer
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writerRef.finishWriting {
                continuation.resume()
            }
        }
        // Read status back on the actor. `status` is final once the completion
        // handler has fired, and nothing on this actor can replace or cancel the
        // writer while `state == .finishing` (there is no cancel()). A future
        // cancel() must preserve this invariant.
        let success = writerRef.status == .completed
        let writerError = writerRef.error

        let url = outputURL

        // Clean up
        assetWriter = nil
        audioInput = nil
        videoInput = nil
        pixelBufferAdaptor = nil
        self.startTime = nil
        pauseOffset = .zero
        lastVideoTimestamp = .zero
        lastAudioTimestamp = .zero
        audioConverter = nil
        recordingId = nil
        state = .idle

        guard success, let url else {
            logger.error("Recording failed: \(writerError?.localizedDescription ?? "unknown error")")
            return nil
        }

        // Read file size from disk
        let fileSize: Int64 = {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int64 else { return 0 }
            return size
        }()

        logger.info("Recording stopped: duration=\(durationSeconds)s, size=\(fileSize) bytes")
        return (url: url, duration: max(0, durationSeconds), fileSize: fileSize)
    }
}

// MARK: - Errors

enum VideoRecorderError: LocalizedError {
    case invalidRecordingId(String)
    case invalidState(String)
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidRecordingId(let id): return "Invalid recording ID (must be UUID): \(id)"
        case .invalidState(let msg): return msg
        case .writerFailed(let msg): return "The video recorder could not start: \(msg)"
        }
    }
}
