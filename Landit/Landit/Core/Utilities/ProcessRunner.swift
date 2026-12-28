import Foundation

/// Result from a child process. Output is drained concurrently so a verbose
/// stderr stream cannot block stdout (or vice versa) while the child runs.
struct ProcessResult: Sendable {
    let stdout: Data
    let stderr: Data
    let terminationStatus: Int32
    let timedOut: Bool
}

/// Runs short-lived helper processes without blocking the main actor.
enum ProcessRunner {
    /// Runs a process and drains both output pipes concurrently.
    ///
    /// The optional timeout is a safety valve for helpers that can otherwise
    /// leave the app waiting forever. A timeout terminates the child and still
    /// returns its captured output for diagnostics.
    static func run(
        executableURL: URL,
        arguments: [String] = [],
        standardInput: Data? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executableURL
                process.arguments = arguments

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                    if let standardInput {
                        try stdinPipe.fileHandleForWriting.write(contentsOf: standardInput)
                    }
                    try stdinPipe.fileHandleForWriting.close()
                } catch {
                    process.terminate()
                    continuation.resume(throwing: error)
                    return
                }

                let stdout = LockedData()
                let stderr = LockedData()
                let readers = DispatchGroup()

                readers.enter()
                DispatchQueue.global(qos: .utility).async {
                    stdout.value = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    readers.leave()
                }

                readers.enter()
                DispatchQueue.global(qos: .utility).async {
                    stderr.value = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    readers.leave()
                }

                let timedOut = LockedFlag()
                var timer: DispatchSourceTimer?
                if let timeout, timeout > 0 {
                    let timeoutTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                    timeoutTimer.schedule(deadline: .now() + timeout)
                    timeoutTimer.setEventHandler {
                        guard process.isRunning else { return }
                        timedOut.value = true
                        process.terminate()
                    }
                    timeoutTimer.resume()
                    timer = timeoutTimer
                }

                process.waitUntilExit()
                timer?.cancel()
                readers.wait()

                continuation.resume(returning: ProcessResult(
                    stdout: stdout.value,
                    stderr: stderr.value,
                    terminationStatus: process.terminationStatus,
                    timedOut: timedOut.value
                ))
            }
        }
    }

    private final class LockedData: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Data()

        var value: Data {
            get { lock.withLock { storage } }
            set { lock.withLock { storage = newValue } }
        }
    }

    private final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = false

        var value: Bool {
            get { lock.withLock { storage } }
            set { lock.withLock { storage = newValue } }
        }
    }
}
