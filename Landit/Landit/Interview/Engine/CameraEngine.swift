import AVFoundation
import CoreImage
import AppKit

/// Camera capture engine for video frames.
///
/// Uses `@unchecked Sendable` because AVCaptureVideoDataOutputSampleBufferDelegate
/// callbacks run on a dedicated `processingQueue`. Actor isolation would require
/// `await` at boundaries, adding latency to frame delivery.
///
/// Thread safety model:
/// - **Control** (`start`, `stop`): main thread only
/// - **Delegate callback** (`captureOutput`): `processingQueue` — reads `onFrame` and
///   writes `lastPixelBuffer` under `bufferLock`
/// - **Observable state** (`isEnabled`, `previewLayer`): main thread only
@Observable
final class CameraEngine: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let processingQueue = DispatchQueue(label: "com.landit.camera")
    var isEnabled = false
    var previewLayer: AVCaptureVideoPreviewLayer?
    // Lock protects _lastPixelBuffer and _onFrame — accessed from processingQueue and main thread
    private let bufferLock = NSLock()
    private var _onFrame: ((CVPixelBuffer) -> Void)?
    private var _lastPixelBuffer: CVPixelBuffer?
    private var lastPixelBuffer: CVPixelBuffer? {
        get { bufferLock.withLock { _lastPixelBuffer } }
        set { bufferLock.withLock { _lastPixelBuffer = newValue } }
    }
    private let ciContext = CIContext()

    func requestAccess() async -> Bool {
        await withCheckedContinuation { cont in
            AVCaptureDevice.requestAccess(for: .video) { granted in
                cont.resume(returning: granted)
            }
        }
    }

    @discardableResult
    func start(onFrame: @escaping (CVPixelBuffer) -> Void) -> Bool {
        bufferLock.withLock { _onFrame = onFrame }
        isEnabled = false

        // Remove any previous inputs/outputs before reconfiguring
        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }

        session.beginConfiguration()
        session.sessionPreset = .medium

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            session.commitConfiguration()
            previewLayer = nil
            return false
        }

        guard session.canAddInput(input) else {
            session.commitConfiguration()
            previewLayer = nil
            return false
        }
        session.addInput(input)

        videoOutput.setSampleBufferDelegate(self, queue: processingQueue)
        videoOutput.alwaysDiscardsLateVideoFrames = true

        guard session.canAddOutput(videoOutput) else {
            session.removeInput(input)
            session.commitConfiguration()
            previewLayer = nil
            return false
        }
        session.addOutput(videoOutput)

        session.commitConfiguration()

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        self.previewLayer = layer

        session.startRunning()
        isEnabled = session.isRunning
        if !isEnabled {
            bufferLock.withLock { _onFrame = nil }
        }
        return isEnabled
    }

    func stop() {
        session.stopRunning()
        isEnabled = false
        bufferLock.withLock {
            _onFrame = nil
            _lastPixelBuffer = nil
        }
    }

    /// Returns a JPEG-encoded frame from the last captured video buffer.
    /// Scaled to maxDimension while preserving aspect ratio.
    func captureJPEGFrame(maxDimension: Int = 640, quality: CGFloat = 0.5) -> Data? {
        guard let pixelBuffer = lastPixelBuffer else { return nil }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)

        // Scale down
        let scale = min(CGFloat(maxDimension) / ciImage.extent.width,
                        CGFloat(maxDimension) / ciImage.extent.height,
                        1.0)
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        guard let tiffData = nsImage.tiffRepresentation,
              let bitmapRep = NSBitmapImageRep(data: tiffData) else { return nil }

        return bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    /// Returns the latest pixel buffer for recording/proctoring.
    func getLatestPixelBuffer() -> CVPixelBuffer? {
        lastPixelBuffer
    }

    // AVCaptureVideoDataOutputSampleBufferDelegate
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // Read callback under lock, invoke outside to avoid holding lock during execution
        let callback: ((CVPixelBuffer) -> Void)? = bufferLock.withLock {
            _lastPixelBuffer = pixelBuffer
            return _onFrame
        }
        callback?(pixelBuffer)
    }
}
