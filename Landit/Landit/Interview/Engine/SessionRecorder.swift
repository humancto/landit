import AVFoundation
import CoreMedia

/// Records interview sessions to disk as .m4a (audio-only) or .mov (audio+video).
actor SessionRecorder {
    enum RecordingMode { case audioOnly, audioVideo }

    enum RecordingError: LocalizedError {
        case writerFailed(String)

        var errorDescription: String? {
            switch self {
            case .writerFailed(let message):
                return "The session recorder could not start: \(message)"
            }
        }
    }

    private var assetWriter: AVAssetWriter?
    private var audioInput: AVAssetWriterInput?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var startTime: CMTime?
    private var outputURL: URL?
    private var isActive = false

    private static var recordingsDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("Landit/recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Starts recording. Returns the output file URL.
    func start(mode: RecordingMode, sessionId: String) throws -> URL {
        try FileManager.default.createDirectory(at: Self.recordingsDirectory, withIntermediateDirectories: true)
        let ext = mode == .audioOnly ? "m4a" : "mov"
        // Live interviews also use AudioRecorder for the transcription file.
        // Keep this raw A/V artifact on a distinct path so the two writers
        // cannot unlink or overwrite each other's output in audio-only mode.
        let url = Self.recordingsDirectory.appendingPathComponent("\(sessionId).session.\(ext)")
        outputURL = url

        // Remove existing file
        try? FileManager.default.removeItem(at: url)

        let fileType: AVFileType = mode == .audioOnly ? .m4a : .mov
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)

        // Audio input (AAC)
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 24000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128000,
        ]
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audio.expectsMediaDataInRealTime = true
        guard writer.canAdd(audio) else {
            throw RecordingError.writerFailed("audio input is not supported")
        }
        writer.add(audio)
        audioInput = audio

        // Video input (H.264, only for audioVideo mode)
        if mode == .audioVideo {
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 1280,
                AVVideoHeightKey: 720,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 2_000_000,
                    AVVideoMaxKeyFrameIntervalKey: 30,
                ] as [String: Any],
            ]
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            video.expectsMediaDataInRealTime = true
            guard writer.canAdd(video) else {
                throw RecordingError.writerFailed("video input is not supported")
            }
            writer.add(video)
            videoInput = video

            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 1280,
                kCVPixelBufferHeightKey as String: 720,
            ]
            pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: video,
                sourcePixelBufferAttributes: attrs
            )
        }

        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "asset writer failed")
        }
        writer.startSession(atSourceTime: .zero)
        guard writer.status == .writing else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "asset writer did not enter writing state")
        }

        assetWriter = writer
        startTime = CMClockGetTime(CMClockGetHostTimeClock())
        isActive = true

        return url
    }

    /// Appends a raw PCM16 audio chunk (typically AI or mixed audio).
    func appendAudioData(_ data: Data, sampleRate: Double = 24000) {
        guard isActive, let audioInput, audioInput.isReadyForMoreMediaData else { return }
        guard let startTime else { return }

        let frameCount = data.count / 2
        guard frameCount > 0 else { return }

        let currentTime = CMClockGetTime(CMClockGetHostTimeClock())
        let elapsed = CMTimeSubtract(currentTime, startTime)

        // Create CMSampleBuffer from PCM16 data
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true) else { return }
        let formatDesc = format.formatDescription

        // CMBlockBuffer is consumed asynchronously by AVAssetWriter. Copy the
        // bytes into Core Media-owned storage instead of retaining a pointer
        // into Data's temporary withUnsafeBytes buffer.
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr, let block = blockBuffer else { return }

        status = data.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: ptr,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        guard status == noErr else { return }

        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTimeMake(value: Int64(frameCount), timescale: Int32(sampleRate)),
            presentationTimeStamp: elapsed,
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

        if status == noErr, let sb = sampleBuffer {
            audioInput.append(sb)
        }
    }

    /// Appends a video frame.
    func appendVideoFrame(_ pixelBuffer: CVPixelBuffer) {
        guard isActive, let videoInput, videoInput.isReadyForMoreMediaData, let startTime else { return }

        let currentTime = CMClockGetTime(CMClockGetHostTimeClock())
        let elapsed = CMTimeSubtract(currentTime, startTime)

        pixelBufferAdaptor?.append(pixelBuffer, withPresentationTime: elapsed)
    }

    /// Stops recording and returns the output URL.
    func stop() async -> URL? {
        guard isActive, let writer = assetWriter else { return nil }
        isActive = false

        audioInput?.markAsFinished()
        videoInput?.markAsFinished()

        // Use nonisolated(unsafe) to work around strict Sendable checks for AVAssetWriter
        nonisolated(unsafe) let unsafeWriter = writer
        let success = await withCheckedContinuation { continuation in
            unsafeWriter.finishWriting {
                continuation.resume(returning: unsafeWriter.status == .completed)
            }
        }

        let url = outputURL
        assetWriter = nil
        audioInput = nil
        videoInput = nil
        pixelBufferAdaptor = nil
        startTime = nil

        return success ? url : nil
    }
}
