import SwiftUI
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import os

/// Manages the recording lifecycle for the Recording Studio.
/// Singleton so recording survives sidebar navigation.
@MainActor @Observable
final class RecordingStudioViewModel {
    static let shared = RecordingStudioViewModel()

    enum RecordingState { case idle, countdown, recording, paused, finishing, error }

    private let logger = Logger(subsystem: "com.landit.app", category: "RecordingStudio")

    // State
    var state: RecordingState = .idle
    var selectedMode: VideoRecordingMode = {
        let raw = UserDefaults.standard.string(forKey: UserDefaultsKey.defaultRecordingMode) ?? ""
        if let mode = VideoRecordingMode(rawValue: raw), mode.isSupported {
            return mode
        }
        return .cameraOnly
    }()
    var title: String = ""
    var elapsedTime: TimeInterval = 0
    var countdownValue: Int = 3
    var errorMessage: String?

    // Engines
    let cameraEngine = CameraEngine()
    let audioEngine = AudioEngine()
    let screenCaptureEngine = ScreenCaptureEngine()
    private let videoRecorder = VideoRecorderEngine()

    // Recording metadata
    private var recordingId: String?
    private var elapsedTimer: Timer?
    private var recordingStartDate: Date?

    /// Whether the mode picker and title field should be interactive.
    var isConfigurable: Bool {
        state == .idle || state == .error
    }

    var elapsedTimeFormatted: String {
        let mins = Int(elapsedTime) / 60
        let secs = Int(elapsedTime) % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    var needsCamera: Bool {
        selectedMode == .cameraOnly
    }

    var needsScreen: Bool {
        selectedMode == .screenOnly
    }

    // MARK: - Preview

    /// Starts camera preview for the current mode. Call on view appear.
    func startPreview() {
        guard needsCamera else { return }
        Task {
            let granted = await cameraEngine.requestAccess()
            guard granted else {
                await MainActor.run {
                    ToastManager.shared.show("Camera access denied — enable in System Settings → Privacy", style: .error)
                }
                return
            }
            await MainActor.run {
                guard cameraEngine.start(onFrame: { [weak self] _ in
                    _ = self
                }) else {
                    ToastManager.shared.show("Camera could not start — check camera permission and other apps using it.", style: .error)
                    return
                }
            }
        }
    }

    /// Stops all previews. Call on view disappear.
    func stopPreview() {
        cameraEngine.stop()
    }

    /// Refreshes screen capture permission and available displays.
    func refreshScreenContent() async {
        await screenCaptureEngine.refreshAvailableContent()
    }

    // MARK: - Mode Switch

    func switchMode(to mode: VideoRecordingMode) {
        guard isConfigurable, mode.isSupported else { return }
        let previousMode = selectedMode
        selectedMode = mode

        // Teardown previous engine if needed
        if previousMode == .cameraOnly || previousMode == .screenCamera {
            cameraEngine.stop()
        }

        // Start new preview
        if needsCamera {
            guard cameraEngine.start(onFrame: { _ in }) else {
                ToastManager.shared.show("Camera could not start — check camera permission and other apps using it.", style: .error)
                return
            }
        }
    }

    // MARK: - Recording Lifecycle

    /// Starts the 3-2-1 countdown, then begins recording.
    func startRecording() {
        guard state == .idle || state == .error else { return }
        errorMessage = nil
        state = .countdown
        countdownValue = 3

        // Countdown timer — writer starts AFTER countdown completes
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            nonisolated(unsafe) let unsafeTimer = timer
            Task { @MainActor [weak self] in
                guard let self, self.state == .countdown else {
                    unsafeTimer.invalidate()
                    return
                }
                self.countdownValue -= 1
                if self.countdownValue <= 0 {
                    unsafeTimer.invalidate()
                    await self.beginRecording()
                }
            }
        }
    }

    /// Actually starts the recording engines after countdown.
    private func beginRecording() async {
        guard state == .countdown else { return }

        let id = UUID().uuidString
        recordingId = id

        do {
            // Start video recorder — read quality preference on MainActor before crossing to actor
            let quality = VideoQuality(
                rawValue: UserDefaults.standard.string(forKey: UserDefaultsKey.videoQuality) ?? ""
            ) ?? .hd720
            _ = try await videoRecorder.start(mode: selectedMode, recordingId: id, quality: quality)

            // Start audio capture — bridge from audio tap thread to actor via Task
            try audioEngine.startCapture { [weak self] buffer in
                guard let self else { return }
                nonisolated(unsafe) let unsafeBuffer = buffer
                Task {
                    await self.videoRecorder.appendAudioBuffer(unsafeBuffer)
                }
            }

            // Start video frame delivery based on mode.
            if selectedMode == .cameraOnly {
                // Restart camera with frame callback for recording
                cameraEngine.stop()
                guard cameraEngine.start(onFrame: { [weak self] pixelBuffer in
                    guard let self else { return }
                    nonisolated(unsafe) let unsafePixelBuffer = pixelBuffer
                    Task {
                        await self.videoRecorder.appendVideoFrame(unsafePixelBuffer)
                    }
                }) else {
                    throw RecordingStudioError.cameraUnavailable
                }
            }

            if needsScreen {
                // Check permission first
                if !screenCaptureEngine.permissionGranted {
                    await screenCaptureEngine.refreshAvailableContent()
                    guard screenCaptureEngine.permissionGranted else {
                        throw RecordingStudioError.screenPermissionDenied
                    }
                }

                try await screenCaptureEngine.startCapture(
                    display: screenCaptureEngine.selectedDisplay
                ) { [weak self] pixelBuffer in
                    guard let self else { return }
                    nonisolated(unsafe) let unsafePixelBuffer = pixelBuffer
                    Task {
                        await self.videoRecorder.appendVideoFrame(unsafePixelBuffer)
                    }
                }
            }

            // Start elapsed timer
            recordingStartDate = Date()
            elapsedTime = 0
            elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let start = self.recordingStartDate else { return }
                    self.elapsedTime = Date().timeIntervalSince(start)
                }
            }

            state = .recording
            logger.info("Recording started: mode=\(self.selectedMode.rawValue), id=\(id)")

        } catch {
            // Drain the recorder so it doesn't get stuck in .recording state
            _ = await videoRecorder.stop()
            await cleanupEngines()
            errorMessage = error.localizedDescription
            state = .error
            logger.error("Failed to start recording: \(error.localizedDescription)")
        }
    }

    func pauseRecording() {
        guard state == .recording else { return }
        Task {
            await videoRecorder.pause()
        }
        elapsedTimer?.invalidate()
        state = .paused
        logger.info("Recording paused")
    }

    func resumeRecording() {
        guard state == .paused else { return }
        Task {
            await videoRecorder.resume()
        }

        // Resume timer from current elapsed time
        let resumeBase = elapsedTime
        let resumeDate = Date()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.elapsedTime = resumeBase + Date().timeIntervalSince(resumeDate)
            }
        }

        state = .recording
        logger.info("Recording resumed")
    }

    func stopRecording() async {
        // Handle stop during countdown
        if state == .countdown {
            state = .idle
            return
        }

        guard state == .recording || state == .paused else { return }
        state = .finishing

        // Stop engines first
        await cleanupEngines()

        // Finalize recording
        guard let result = await videoRecorder.stop() else {
            errorMessage = "Recording failed — file could not be saved."
            state = .error
            return
        }

        // Save to database
        let id = recordingId ?? UUID().uuidString
        let now = CachedFormatters.iso8601.string(from: Date())
        let recording = VideoRecording(
            id: id,
            title: title.isEmpty ? "Recording \(Date().formatted(date: .abbreviated, time: .shortened))" : title,
            mode: selectedMode,
            filePath: "video/\(id).mov",
            thumbnailPath: "video/thumbs/\(id).jpg",
            duration: result.duration,
            fileSize: result.fileSize,
            transcriptJSON: "[]",
            analysisJSON: "{}",
            tags: "",
            applicationId: nil,
            status: .saved,
            createdAt: now,
            updatedAt: now
        )

        var dbSaveSucceeded = false
        do {
            try await VideoRecordingStore.shared.save(recording)
            dbSaveSucceeded = true
            logger.info("Recording saved: \(id), duration=\(result.duration)s")
        } catch {
            logger.error("Failed to save recording: \(error.localizedDescription)")
            errorMessage = "Recording saved to disk but database save failed."
        }

        // Reset state immediately so user can start a new recording
        title = ""
        elapsedTime = 0
        recordingId = nil
        recordingStartDate = nil
        state = .idle

        // Generate thumbnail off the critical path (fire-and-forget)
        if dbSaveSucceeded, let videoURL = recording.videoURL, let thumbURL = recording.thumbnailURL {
            Task.detached(priority: .utility) { [weak self] in
                await self?.generateThumbnail(videoURL: videoURL, thumbnailURL: thumbURL)
            }
        }
    }

    // MARK: - Thumbnail

    private func generateThumbnail(videoURL: URL, thumbnailURL: URL) async {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 360)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity

        let time = CMTime(seconds: 2.0, preferredTimescale: 600)
        do {
            let (cgImage, _) = try await generator.image(at: time)
            guard let destination = CGImageDestinationCreateWithURL(
                thumbnailURL as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else {
                logger.warning("Thumbnail: failed to create image destination")
                return
            }
            CGImageDestinationAddImage(destination, cgImage, [
                kCGImageDestinationLossyCompressionQuality: 0.8
            ] as CFDictionary)
            if !CGImageDestinationFinalize(destination) {
                logger.warning("Thumbnail: failed to write JPEG to disk")
            }
        } catch {
            logger.warning("Thumbnail generation failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Cleanup

    /// Stops all capture engines. Call before stopping recorder or on view disappear.
    private func cleanupEngines() async {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        audioEngine.stopCapture()
        cameraEngine.stop()
        await screenCaptureEngine.stopCapture()
    }

    /// Releases preview resources on view disappear. Does NOT stop an active
    /// recording — the singleton VM survives navigation and the user must
    /// explicitly stop via the Stop button.
    func cleanup() {
        Task {
            await cleanupEngines()
        }
    }
}

// MARK: - Errors

enum RecordingStudioError: LocalizedError {
    case screenPermissionDenied
    case cameraUnavailable

    var errorDescription: String? {
        switch self {
        case .screenPermissionDenied:
            return "Screen recording permission is required. Please grant access in System Settings > Privacy & Security > Screen Recording."
        case .cameraUnavailable:
            return "Camera could not start. Check camera permission and that no other app is using it."
        }
    }
}
