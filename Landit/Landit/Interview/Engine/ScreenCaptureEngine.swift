// @preconcurrency: SCShareableContent/SCDisplay/SCWindow are not Sendable in the macOS 15.5 SDK
// (Xcode 16.4) but are in the 26 SDK. All uses here are MainActor-confined or short-lived.
// CAUTION: this import silences Sendable diagnostics for every ScreenCaptureKit type in this
// file, on every SDK. The compiler will not flag a new SCStream/SCDisplay/SCWindow/
// SCShareableContent value crossing an isolation boundary here, so review such edits by hand
// against the isolation model documented on ScreenCaptureEngine below.
@preconcurrency import ScreenCaptureKit
import CoreMedia
import os

/// Captures screen content using ScreenCaptureKit.
/// Delivers CVPixelBuffer frames via callback for recording or preview.
///
/// Uses `@unchecked Sendable` with dual isolation model:
/// - **Observable state** (`isCapturing`, `availableDisplays`, etc.): `@MainActor`-isolated
/// - **Stream state** (`_stream`, `_onVideoFrame`, `_lastPixelBuffer`): `stateLock`-protected
/// - **Delegate callbacks** (`stream(_:didOutput:)`, `stream(_:didStopWithError:)`):
///   run on `processingQueue`, read callback under lock, invoke outside lock
@Observable
final class ScreenCaptureEngine: NSObject, @unchecked Sendable, SCStreamOutput, SCStreamDelegate {

    private let logger = Logger(subsystem: "com.landit.app", category: "ScreenCaptureEngine")

    // Observable state — mutated only on MainActor
    @MainActor var isCapturing = false
    @MainActor var availableDisplays: [SCDisplay] = []
    @MainActor var availableWindows: [SCWindow] = []
    @MainActor var selectedDisplay: SCDisplay?
    @MainActor var permissionGranted = false
    @MainActor var captureError: Error?

    // Thread-safe state — guarded by stateLock
    private let stateLock = NSLock()
    private var _stream: SCStream?
    private var _onVideoFrame: ((CVPixelBuffer) -> Void)?
    private var _lastPixelBuffer: CVPixelBuffer?

    private let processingQueue = DispatchQueue(label: "com.landit.screencapture")

    private var stream: SCStream? {
        get { stateLock.withLock { _stream } }
        set { stateLock.withLock { _stream = newValue } }
    }

    private var onVideoFrame: ((CVPixelBuffer) -> Void)? {
        get { stateLock.withLock { _onVideoFrame } }
        set { stateLock.withLock { _onVideoFrame = newValue } }
    }

    /// Thread-safe access to the latest captured pixel buffer.
    var lastPixelBuffer: CVPixelBuffer? {
        get { stateLock.withLock { _lastPixelBuffer } }
        set { stateLock.withLock { _lastPixelBuffer = newValue } }
    }

    // MARK: - Refresh Available Content

    /// Fetches available displays and windows. Triggers permission prompt on first call.
    @MainActor
    func refreshAvailableContent() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

            availableDisplays = content.displays
            availableWindows = content.windows.filter { window in
                guard let bundleId = window.owningApplication?.bundleIdentifier else { return false }
                if bundleId == Bundle.main.bundleIdentifier { return false }
                guard let title = window.title, !title.isEmpty else { return false }
                return true
            }
            permissionGranted = true
            captureError = nil

            if selectedDisplay == nil {
                selectedDisplay = availableDisplays.first
            }

            logger.info("Refreshed content: \(self.availableDisplays.count) displays, \(self.availableWindows.count) windows")
        } catch {
            permissionGranted = false
            captureError = error
            availableDisplays = []
            availableWindows = []
            logger.error("Failed to get shareable content: \(error.localizedDescription)")
        }
    }

    // MARK: - Start Capture

    /// Starts screen capture for the given display.
    /// If already capturing, stops the current stream first.
    /// Callers should use `[weak self]` in the onVideoFrame closure to avoid retain cycles.
    @MainActor
    func startCapture(display: SCDisplay?, onVideoFrame: @escaping (CVPixelBuffer) -> Void) async throws {
        // Stop existing capture if active
        if isCapturing {
            await stopCapture()
        }

        let resolvedDisplay: SCDisplay
        if let display {
            resolvedDisplay = display
        } else if let first = availableDisplays.first {
            resolvedDisplay = first
        } else {
            throw ScreenCaptureError.noDisplayAvailable
        }

        // Build content filter — exclude our own app
        let filter: SCContentFilter
        if let bundleId = Bundle.main.bundleIdentifier {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let excludedApps = content.applications.filter { $0.bundleIdentifier == bundleId }
            filter = SCContentFilter(display: resolvedDisplay, excludingApplications: excludedApps, exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: resolvedDisplay, excludingApplications: [], exceptingWindows: [])
        }

        // Configure stream
        let config = SCStreamConfiguration()
        let displayWidth = Int(resolvedDisplay.width)
        let displayHeight = Int(resolvedDisplay.height)

        // Cap at 1920 wide, preserve aspect ratio, round to even for H.264
        if displayWidth > 1920 {
            let scale = 1920.0 / Double(displayWidth)
            config.width = 1920
            config.height = Int(Double(displayHeight) * scale) & ~1 // round to even
        } else {
            config.width = displayWidth & ~1
            config.height = displayHeight & ~1
        }

        config.minimumFrameInterval = CMTime(value: 1, timescale: 30) // 30fps
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.capturesAudio = false // AudioEngine handles mic separately

        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: processingQueue)

        try await newStream.startCapture()

        // Assign callback and stream together after startCapture succeeds,
        // so a delayed didStopWithError from the old stream can't nil the new callback
        self.onVideoFrame = onVideoFrame
        stream = newStream
        isCapturing = true
        selectedDisplay = resolvedDisplay
        captureError = nil

        logger.info("Started screen capture: \(config.width)x\(config.height) @ 30fps")
    }

    // MARK: - Stop Capture

    /// Stops the current screen capture. No-op if not capturing.
    @MainActor
    func stopCapture() async {
        guard let currentStream = stream else { return }

        // Reset observable state first to prevent re-entrant startCapture issues
        isCapturing = false

        // Clear lock-protected state
        stream = nil
        onVideoFrame = nil
        lastPixelBuffer = nil

        do {
            try await currentStream.stopCapture()
        } catch {
            logger.warning("Error stopping capture: \(error.localizedDescription)")
        }

        logger.info("Stopped screen capture")
    }

    // MARK: - SCStreamOutput

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // Lock-protected writes — safe from any thread
        self.lastPixelBuffer = pixelBuffer
        // Read callback under lock then invoke outside to avoid holding lock during call
        let callback = self.onVideoFrame
        callback?(pixelBuffer)
    }

    // MARK: - SCStreamDelegate

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        // Clean up lock-protected state
        self.stream = nil
        self.onVideoFrame = nil
        self.lastPixelBuffer = nil

        // Update observable state on MainActor
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isCapturing = false
            self.captureError = error
            self.logger.error("Stream stopped with error: \(error.localizedDescription)")
        }
    }

    // MARK: - Teardown

    deinit {
        let streamRef = stateLock.withLock { _stream }
        if let streamRef {
            Task.detached(priority: .high) {
                try? await streamRef.stopCapture()
            }
        }
    }
}

// MARK: - Errors

enum ScreenCaptureError: LocalizedError {
    case noDisplayAvailable

    var errorDescription: String? {
        switch self {
        case .noDisplayAvailable: return "No display available for screen capture"
        }
    }
}
