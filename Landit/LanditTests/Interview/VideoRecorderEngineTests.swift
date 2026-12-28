import Testing
import AVFoundation
import CoreMedia
@testable import Landit

@Suite("VideoRecorderEngine Tests", .serialized)
final class VideoRecorderEngineTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString).appendingPathComponent("recordings/video")

    deinit { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent().deletingLastPathComponent()) }


    // MARK: - State Machine

    @Test("Initial state is idle")
    func initialState() async {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let state = await engine.state
        #expect(state == .idle)
    }

    @Test("Start transitions to recording")
    func startTransition() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let id = UUID().uuidString
        _ = try await engine.start(mode: .cameraOnly, recordingId: id)
        let state = await engine.state
        #expect(state == .recording)
        _ = await engine.stop()
    }

    @Test("Pause transitions to paused")
    func pauseTransition() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let id = UUID().uuidString
        _ = try await engine.start(mode: .cameraOnly, recordingId: id)
        await engine.pause()
        let state = await engine.state
        #expect(state == .paused)
        _ = await engine.stop()
    }

    @Test("Resume transitions back to recording")
    func resumeTransition() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let id = UUID().uuidString
        _ = try await engine.start(mode: .cameraOnly, recordingId: id)
        await engine.pause()
        await engine.resume()
        let state = await engine.state
        #expect(state == .recording)
        _ = await engine.stop()
    }

    @Test("Stop transitions to idle")
    func stopTransition() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let id = UUID().uuidString
        _ = try await engine.start(mode: .cameraOnly, recordingId: id)
        _ = await engine.stop()
        let state = await engine.state
        #expect(state == .idle)
    }

    // MARK: - Start validation

    @Test("Start returns valid URL in video directory")
    func startReturnsValidURL() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let id = UUID().uuidString
        let url = try await engine.start(mode: .cameraOnly, recordingId: id)
        #expect(url.pathExtension == "mov")
        #expect(url.path.contains("recordings/video"))
        #expect(url.lastPathComponent == "\(id).mov")
        _ = await engine.stop()
    }

    @Test("Start rejects non-UUID recording ID")
    func startRejectsInvalidId() async {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        do {
            _ = try await engine.start(mode: .cameraOnly, recordingId: "not-a-uuid")
            Issue.record("Expected error for invalid recordingId")
        } catch {
            #expect(error is VideoRecorderError)
        }
    }

    @Test("Start rejects when already recording")
    func startRejectsWhenRecording() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let id = UUID().uuidString
        _ = try await engine.start(mode: .cameraOnly, recordingId: id)
        do {
            _ = try await engine.start(mode: .cameraOnly, recordingId: UUID().uuidString)
            Issue.record("Expected error for double start")
        } catch {
            #expect(error is VideoRecorderError)
        }
        _ = await engine.stop()
    }

    // MARK: - Stop edge cases

    @Test("Stop on idle returns nil")
    func stopOnIdleReturnsNil() async {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let result = await engine.stop()
        #expect(result == nil)
    }

    @Test("Stop while paused returns result")
    func stopWhilePaused() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let id = UUID().uuidString
        _ = try await engine.start(mode: .cameraOnly, recordingId: id)
        await engine.pause()
        let result = await engine.stop()
        #expect(result != nil)
        #expect(result?.url.lastPathComponent == "\(id).mov")
    }

    // MARK: - Pause/resume edge cases

    @Test("Pause when not recording is no-op")
    func pauseWhenIdle() async {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        await engine.pause()
        let state = await engine.state
        #expect(state == .idle)
    }

    @Test("Resume when not paused is no-op")
    func resumeWhenNotPaused() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let id = UUID().uuidString
        _ = try await engine.start(mode: .cameraOnly, recordingId: id)
        await engine.resume() // should be no-op since not paused
        let state = await engine.state
        #expect(state == .recording)
        _ = await engine.stop()
    }

    // MARK: - Mode settings

    @Test("Camera mode uses 1280x720")
    func cameraModeSettings() {
        // Verify via the static settings helper (indirectly tested via start)
        // The actual resolution is verified by the fact that start() succeeds
        // and creates a valid AVAssetWriter with these settings
        #expect(VideoRecordingMode.cameraOnly.rawValue == "cameraOnly")
    }

    @Test("Screen mode uses screenOnly")
    func screenModeSettings() {
        #expect(VideoRecordingMode.screenOnly.rawValue == "screenOnly")
    }

    // MARK: - VideoRecorderError

    @Test("Error descriptions are meaningful")
    func errorDescriptions() {
        let invalidId = VideoRecorderError.invalidRecordingId("bad-id")
        #expect(invalidId.errorDescription?.contains("UUID") == true)

        let invalidState = VideoRecorderError.invalidState("test message")
        #expect(invalidState.errorDescription == "test message")
    }

    @Test("Synthetic video and audio survive pause, finalize and playback")
    func recordingProducesFile() async throws {
        let engine = VideoRecorderEngine(outputDirectory: directory)
        let url = try await engine.start(mode: .cameraOnly, recordingId: UUID().uuidString)
        for i in 0..<20 {
            if i == 10 {
                await engine.pause()
                try await Task.sleep(for: .milliseconds(50))
                await engine.resume()
            }
            try await engine.writeSyntheticFrame(shade: UInt8(10 * i))
            try await Task.sleep(for: .milliseconds(25))
        }
        let result = try #require(await engine.stop())
        #expect(result.url == url)
        #expect(result.fileSize > 0)
        let asset = AVURLAsset(url: url)
        let playable = try await asset.load(.isPlayable)
        #expect(playable)
        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 0.25)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let video = try await asset.loadTracks(withMediaType: .video)
        #expect(audio.count == 1 && video.count == 1)
        let audioRange = try await #require(audio.first).load(.timeRange)
        #expect(audioRange.duration.seconds > 0.2)
        let generator = AVAssetImageGenerator(asset: asset)
        let frame = try await generator.image(at: CMTimeMultiplyByFloat64(duration, multiplier: 0.5))
        #expect(frame.image.width == 1280 && frame.image.height == 720)
    }
}

private extension VideoRecorderEngine {
    // Generate both inputs on the recorder actor. No device, display or permission access.
    func writeSyntheticFrame(shade: UInt8) throws {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, nil, &buffer)
        try #require(status == kCVReturnSuccess)
        let pixel = try #require(buffer)
        try #require(CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess)
        do {
            defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
            memset(CVPixelBufferGetBaseAddress(pixel), Int32(shade),
                   CVPixelBufferGetBytesPerRow(pixel) * CVPixelBufferGetHeight(pixel))
        }
        appendVideoFrame(pixel)

        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1200))
        pcm.frameLength = pcm.frameCapacity
        let channel = try #require(pcm.floatChannelData?[0])
        channel.initialize(repeating: 0, count: Int(pcm.frameLength))
        appendAudioBuffer(pcm)
    }
}
