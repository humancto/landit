import AVFoundation
import Foundation
import Testing
@testable import Landit

@Suite("AVAudioConverter single-buffer helper")
struct AudioConverterSingleBufferTests {
    private static func floatFormat(sampleRate: Double) throws -> AVAudioFormat {
        try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false))
    }

    /// Mono non-interleaved Float32 buffer containing a 440 Hz sine.
    private static func sineBuffer(sampleRate: Double = 48000, frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer {
        let format = try floatFormat(sampleRate: sampleRate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<Int(frames) {
            samples[i] = 0.5 * Float(sin(2.0 * Double.pi * 440.0 * Double(i) / sampleRate))
        }
        return buffer
    }

    @Test func convertToPCM16At16kHzResamples48kFloat32() throws {
        let buffer = try Self.sineBuffer(frames: 4800)
        let data = try #require(AudioEngine().convertToPCM16At16kHz(buffer))
        // Nominal output is 4800 * 16000/48000 frames * 2 bytes = 3200 bytes.
        // A single-shot call holds back the sample-rate converter's filter
        // latency (~240 frames); measured on macOS 26 / Swift 6.3.3 it yields
        // 1360 frames = 2720 bytes. Allow [0.75x, 1.0x] of nominal.
        #expect(data.count % 2 == 0)
        #expect((2400...3200).contains(data.count))
    }

    @Test func convertSingleBufferSecondCallReturnsNoDataNow() throws {
        let buffer = try Self.sineBuffer(frames: 64)
        let box = SingleBufferInput(buffer: buffer)
        let block = AVAudioConverter.makeInputBlock(box)
        var status = AVAudioConverterInputStatus.endOfStream

        let first = block(64, &status)
        #expect(status == .haveData)
        #expect(first === buffer)

        let second = block(64, &status)
        #expect(status == .noDataNow)
        #expect(second == nil)
    }

    @Test func convertSingleBufferReturnsNilErrorOnSuccess() throws {
        let input = try Self.sineBuffer(frames: 4800)
        let outFormat = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true))
        let converter = try #require(AVAudioConverter(from: input.format, to: outFormat))
        let output = try #require(AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: 1600))

        let error = converter.convertSingleBuffer(input, into: output)
        #expect(error == nil)
        #expect(output.frameLength > 0)
    }
}
