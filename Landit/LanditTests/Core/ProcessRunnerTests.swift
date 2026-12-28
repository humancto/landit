import Foundation
import Testing
@testable import Landit

@Test func processRunnerDrainsStdoutAndStderrConcurrently() async throws {
    let script = """
    i=0
    while [ \"$i\" -lt 4000 ]; do
        printf 'stdout-%s\\n' \"$i\"
        printf 'stderr-%s\\n' \"$i\" >&2
        i=$((i + 1))
    done
    """

    let result = try await ProcessRunner.run(
        executableURL: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", script],
        timeout: 10
    )

    #expect(result.terminationStatus == 0)
    #expect(!result.timedOut)
    #expect(result.stdout.count > 30_000)
    #expect(result.stderr.count > 30_000)
    #expect(String(data: result.stdout, encoding: .utf8)?.contains("stdout-3999") == true)
    #expect(String(data: result.stderr, encoding: .utf8)?.contains("stderr-3999") == true)
}
