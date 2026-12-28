import Foundation

/// A FIFO async lock that serializes backup and restore work.
///
/// Unlike `BackgroundRunGate` (non-blocking `acquire() -> Bool`), callers
/// here wait their turn. The lock is released in a `defer`, so it is freed on
/// every exit path, including thrown errors.
actor BackupGate {
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func withLock<T: Sendable>(_ body: @Sendable () async throws -> T) async rethrows -> T {
        await acquire()
        defer { release() }
        return try await body()
    }

    /// Exposed for tests: whether someone currently holds the lock.
    var isHeld: Bool { isLocked }

    private func acquire() async {
        guard isLocked else {
            isLocked = true
            return
        }
        // Not cancellable: the work under the lock is bounded.
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            isLocked = false
        } else {
            // Ownership passes directly to the next waiter; isLocked stays true.
            waiters.removeFirst().resume()
        }
    }
}
