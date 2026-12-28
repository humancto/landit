import Testing
@testable import Landit

@Suite("ScreenCaptureEngine Tests")
struct ScreenCaptureEngineTests {

    @Test("Initial state is not capturing")
    @MainActor
    func initialState() {
        let engine = ScreenCaptureEngine()
        #expect(engine.isCapturing == false)
        #expect(engine.availableDisplays.isEmpty)
        #expect(engine.availableWindows.isEmpty)
        #expect(engine.selectedDisplay == nil)
        #expect(engine.permissionGranted == false)
        #expect(engine.captureError == nil)
    }

    @Test("lastPixelBuffer returns nil initially")
    func noPixelBuffer() {
        let engine = ScreenCaptureEngine()
        #expect(engine.lastPixelBuffer == nil)
    }

    @Test("stopCapture when not capturing is no-op")
    @MainActor
    func stopWhenNotCapturing() async {
        let engine = ScreenCaptureEngine()
        await engine.stopCapture()
        #expect(engine.isCapturing == false)
        #expect(engine.lastPixelBuffer == nil)
    }

    @Test("ScreenCaptureError has description")
    func errorDescription() {
        let error = ScreenCaptureError.noDisplayAvailable
        #expect(error.errorDescription?.contains("display") == true)
    }

    @Test("startCapture without display throws noDisplayAvailable")
    @MainActor
    func startWithoutDisplay() async {
        let engine = ScreenCaptureEngine()
        do {
            try await engine.startCapture(display: nil, onVideoFrame: { _ in })
            Issue.record("Expected error for no display")
        } catch let error as ScreenCaptureError {
            #expect(error == .noDisplayAvailable)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }
}
