import AVFoundation
#if DEBUG
import Darwin
#endif

/// One-shot input state for `AVAudioConverter.convertSingleBuffer(_:into:)`.
///
/// `SingleBufferInput` is `@unchecked Sendable` because of an invariant about
/// this box, not about the converter. `AVAudioConverter.convert(to:error:withInputFrom:)`
/// invokes the input block synchronously on the calling thread and does not
/// retain it after returning. Each box is created, used and discarded inside
/// one `convertSingleBuffer` call, so no two threads ever touch the same box.
///
/// This says nothing about the `AVAudioConverter` itself. The converter is not
/// thread-safe, and callers are responsible for serialising access to it.
/// (`AudioEngine` currently uses its converter outside `converterLock`; see
/// the note on `AudioEngine.convertToPCM16At16kHz`.)
///
/// In DEBUG builds the invariant is enforced: the input block asserts that it
/// runs on the thread that called `convert` and that `convert` has not yet
/// returned.
final class SingleBufferInput: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
    var consumed = false
    #if DEBUG
    var callerThread: mach_port_t = 0
    var callReturned = false
    #endif

    init(buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
        #if DEBUG
        self.callerThread = pthread_mach_thread_np(pthread_self())
        #endif
    }
}

extension AVAudioConverter {
    /// Builds the input block that feeds `box.buffer` exactly once:
    /// the first call returns `.haveData` with the buffer, every later call
    /// returns `.noDataNow` with nil.
    static func makeInputBlock(_ box: SingleBufferInput) -> AVAudioConverterInputBlock {
        return { _, outStatus in
            #if DEBUG
            assert(
                pthread_mach_thread_np(pthread_self()) == box.callerThread,
                "AVAudioConverter called the input block on a different thread; SingleBufferInput's Sendable justification no longer holds"
            )
            assert(!box.callReturned, "input block invoked after convert(to:error:withInputFrom:) returned")
            #endif
            if box.consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            box.consumed = true
            outStatus.pointee = .haveData
            return box.buffer
        }
    }

    /// Converts a single input buffer into `output`, feeding the input exactly
    /// once. Returns the converter error, or nil on success.
    func convertSingleBuffer(_ input: AVAudioPCMBuffer, into output: AVAudioPCMBuffer) -> NSError? {
        let box = SingleBufferInput(buffer: input)
        var error: NSError?
        convert(to: output, error: &error, withInputFrom: Self.makeInputBlock(box))
        #if DEBUG
        box.callReturned = true
        #endif
        return error
    }
}
