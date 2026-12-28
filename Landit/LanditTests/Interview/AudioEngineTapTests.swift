import AVFoundation
import Foundation
import Testing
@testable import Landit

@Suite("AudioEngine tap thread-safety")
struct AudioEngineTapTests {
    /// The tap callback parameter must be `@Sendable`; this fails to compile otherwise.
    @Test func startCaptureAcceptsSendableCallback() {
        let engine = AudioEngine()
        let callback: @Sendable (AVAudioPCMBuffer) -> Void = { _ in }
        let start: (@escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> Void = engine.startCapture
        _ = (start, callback)
        #expect(!engine.isRecording)
    }

    /// Converter state is shared between the tap thread and stopCapture; hammer both.
    @Test func convertAndStopCaptureRaceSafely() async throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false))
        let engine = AudioEngine()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for _ in 0..<20 {
                    guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960) else { continue }
                    buf.frameLength = 960
                    _ = engine.convertToPCM16At16kHz(buf)
                }
            }
            group.addTask {
                for _ in 0..<20 { engine.stopCapture() }
            }
        }
        #expect(!engine.isRecording)
    }
}
