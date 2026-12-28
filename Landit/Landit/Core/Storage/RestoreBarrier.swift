import Foundation
import GRDB

/// Durable write barrier armed on the live writer connection for the final
/// stage of a restore.
///
/// `PRAGMA query_only` alone is not durable: GRDB resets it to 0 whenever a
/// read-only scope on the writer connection ends (for example when a
/// `ValueObservation` starts). A transaction observer whose
/// `databaseWillCommit()` throws vetoes every commit through SQLite's commit
/// hook and stays installed until it is explicitly removed, so it is the
/// primary barrier. `query_only` is kept as a second layer.
final class RestoreBarrier: TransactionObserver, Sendable {
    init() {}

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool { true }
    func databaseDidChange(with event: DatabaseEvent) {}
    func databaseWillCommit() throws { throw RestoreError.restoreInProgress }
    func databaseDidCommit(_ db: Database) {}
    func databaseDidRollback(_ db: Database) {}
}

extension Database {
    /// Installs `barrier` for the lifetime of this connection and turns on
    /// `query_only`. Idempotent. Must be called outside a transaction.
    func armRestoreBarrier(_ barrier: RestoreBarrier) throws {
        remove(transactionObserver: barrier)
        add(transactionObserver: barrier, extent: .databaseLifetime)
        try execute(sql: "PRAGMA query_only = ON")
    }

    /// Removes `barrier` and turns `query_only` back off.
    func disarmRestoreBarrier(_ barrier: RestoreBarrier) throws {
        remove(transactionObserver: barrier)
        try execute(sql: "PRAGMA query_only = OFF")
    }
}
