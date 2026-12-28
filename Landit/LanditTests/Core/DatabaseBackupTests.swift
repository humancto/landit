import CryptoKit
import Foundation
import GRDB
import os
import Testing
@testable import Landit

// MARK: - Helpers

/// A temp "Application Support/Landit" with an on-disk WAL pool at v14.
struct BackupTestEnv {
    let root: URL
    let pool: DatabasePool
    let backups: URL
    let hooks = BackupTestHooks()
    /// Per-env gate so parallel tests never contend on (or assert against)
    /// the process-wide `DatabaseBackupManager.sharedGate`.
    let gate = BackupGate()

    init() throws {
        root = try MigrationFixture.tempDirectory()
        pool = try DatabasePool(
            path: root.appendingPathComponent("landit.sqlite").path,
            configuration: AppDatabase.makeConfiguration()
        )
        try AppDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false).migrate(pool)
        backups = root.appendingPathComponent("Backups", isDirectory: true)
    }

    func manager(now: @escaping @Sendable () -> Date = { Date() }, backups: URL? = nil) -> DatabaseBackupManager {
        DatabaseBackupManager(dbWriter: pool, directory: backups ?? self.backups, now: now, hooks: hooks, gate: gate)
    }

    func insertContacts(_ ids: [String]) throws {
        try pool.write { db in
            for id in ids {
                try db.execute(sql: "INSERT INTO contacts (id, name) VALUES (?, ?)", arguments: [id, "Name \(id)"])
            }
        }
    }

    func contactIDs() throws -> [String] {
        try pool.read { try String.fetchAll($0, sql: "SELECT id FROM contacts ORDER BY id") }
    }

    func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []).sorted()
    }

    func liveSHA() throws -> String {
        _ = try pool.writeWithoutTransaction { try $0.checkpoint(.truncate) }
        let data = try Data(contentsOf: root.appendingPathComponent("landit.sqlite"))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func cleanup() {
        try? pool.close()
        try? FileManager.default.removeItem(at: root)
    }
}

/// Thread-safe recorder for closures that cross concurrency domains.
final class Recorder<Value: Sendable>: Sendable {
    private let lock: OSAllocatedUnfairLock<Value>
    init(_ initial: Value) { lock = OSAllocatedUnfairLock(initialState: initial) }
    var value: Value { lock.withLock { $0 } }
    func update(_ body: @Sendable (inout Value) -> Void) { lock.withLock { body(&$0) } }
}

/// Runs `op` and fails the test (instead of hanging the suite) when it does
/// not finish within `seconds`, e.g. because of a leaked gate lock.
func finishes<T: Sendable>(
    within seconds: Double,
    _ op: @escaping @Sendable () async throws -> T
) async throws -> T? {
    let result = Recorder<Result<T, any Error>?>(nil)
    let task = Task {
        do {
            let value = try await op()
            result.update { $0 = .success(value) }
        } catch {
            result.update { $0 = .failure(error) }
        }
    }
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let outcome = result.value { return try outcome.get() }
        try await Task.sleep(for: .milliseconds(20))
    }
    task.cancel()
    Issue.record("Operation did not finish within \(seconds)s")
    return nil
}

private func noQuiesce() -> @Sendable () async throws -> Void { { } }

private func isWriteRejected(_ error: any Error) -> Bool {
    if let restore = error as? RestoreError, restore == .restoreInProgress { return true }
    if let db = error as? DatabaseError, db.resultCode == .SQLITE_READONLY { return true }
    return false
}

private func expectRestoreError(
    _ expected: (RestoreError) -> Bool,
    _ body: () async throws -> Void
) async {
    do {
        try await body()
        Issue.record("Expected RestoreError, got success")
    } catch let error as RestoreError {
        #expect(expected(error), "Unexpected RestoreError: \(error)")
    } catch {
        Issue.record("Expected RestoreError, got \(error)")
    }
}

// MARK: - 1. Create

@Test func backupCreatesSingleDeleteModeFileWithStrictPermissions() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["a", "b", "c"])

    let info = try await env.manager().createBackup(kind: .manual)

    #expect(info.kind == .manual)
    #expect(info.verification == .full)
    #expect(env.files() == [info.fileName])
    let fm = FileManager.default
    let fileMode = (try fm.attributesOfItem(atPath: info.url.path)[.posixPermissions] as? NSNumber)?.intValue
    let dirMode = (try fm.attributesOfItem(atPath: env.backups.path)[.posixPermissions] as? NSNumber)?.intValue
    #expect(fileMode == 0o600)
    #expect(dirMode == 0o700)
    #expect(DatabaseBackupManager.headerIsRollbackJournal(path: info.url.path))

    var config = Configuration()
    config.readonly = true
    let copy = try DatabaseQueue(path: info.url.path, configuration: config)
    let (count, integrity) = try await copy.read { db in
        (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM contacts"), try AppDatabase.integrityCheckRows(db))
    }
    try copy.close()
    #expect(count == 3)
    #expect(integrity == ["ok"])
    #expect(env.files() == [info.fileName])
}

@Test func backupFilenameParserHandlesCountersAndIgnoresOthers() {
    let dir = URL(fileURLWithPath: "/tmp")
    let a = BackupInfo.parse(url: dir.appendingPathComponent("landit-scheduled-20260102-030405.sqlite"))
    let b = BackupInfo.parse(url: dir.appendingPathComponent("landit-scheduled-20260102-030405-3.sqlite"))
    #expect(a?.kind == .scheduled)
    #expect(a?.counter == 1)
    #expect(b?.counter == 3)
    #expect(BackupInfo.newestFirst(b!, a!))
    #expect(BackupInfo.parse(url: dir.appendingPathComponent("landit-other-20260102-030405.sqlite")) == nil)
    #expect(BackupInfo.parse(url: dir.appendingPathComponent("notes.txt")) == nil)
    #expect(BackupInfo.parse(url: dir.appendingPathComponent("landit-manual-20260102-030405.sqlite.partial")) == nil)
}

@Test func sameSecondBackupsGetCounterSuffix() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    let fixed = Date(timeIntervalSince1970: 1_800_000_000)
    let manager = env.manager(now: { fixed })
    let first = try await manager.createBackup(kind: .manual)
    let second = try await manager.createBackup(kind: .manual)
    #expect(first.counter == 1)
    #expect(second.counter == 2)
    let listed = try await manager.listBackups()
    #expect(listed.map(\.fileName) == [second.fileName, first.fileName])
}

// MARK: - 2. Prune

@Test func pruneKeepsNewestPerKindAndRemovesOldStrays() throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    let fm = FileManager.default
    try fm.createDirectory(at: env.backups, withIntermediateDirectories: true)
    func touch(_ name: String, age: TimeInterval = 0) throws {
        let path = env.backups.appendingPathComponent(name).path
        fm.createFile(atPath: path, contents: Data("x".utf8))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: path)
    }
    for day in 1...9 { try touch(String(format: "landit-scheduled-202601%02d-000000.sqlite", day)) }
    try touch("landit-scheduled-20260109-000000-2.sqlite")   // same-second counter, newest
    for day in 1...4 { try touch(String(format: "landit-preRestore-202601%02d-000000.sqlite", day)) }
    for day in 1...5 { try touch(String(format: "landit-preMigration-202601%02d-000000.sqlite", day)) }
    try touch("unrelated.sqlite", age: 86_400)
    try touch("landit-manual-20260101-000000.sqlite.partial-journal", age: 7200)
    try touch("landit-manual-20260101-000000.sqlite.partial-wal", age: 7200)
    try touch("landit-manual-20260101-000001.sqlite.partial", age: 60)          // fresh: kept
    try touch(".staging-OLD.sqlite", age: 7200)
    try touch(".staging-INFLIGHT.sqlite", age: 7200)

    let inflight = env.backups.appendingPathComponent(".staging-INFLIGHT.sqlite").path
    env.manager()._prune(excluding: [inflight])

    let files = Set(env.files())
    let scheduled = files.filter { $0.hasPrefix("landit-scheduled-") }
    #expect(scheduled.count == 7)
    #expect(scheduled.contains("landit-scheduled-20260109-000000-2.sqlite"))
    #expect(!scheduled.contains("landit-scheduled-20260103-000000.sqlite"))
    #expect(scheduled.contains("landit-scheduled-20260104-000000.sqlite"))
    #expect(files.filter { $0.hasPrefix("landit-preRestore-") }.count == 3)
    #expect(!files.contains("landit-preRestore-20260101-000000.sqlite"))
    #expect(files.filter { $0.hasPrefix("landit-preMigration-") }.count == 3)
    #expect(files.contains("unrelated.sqlite"))
    #expect(!files.contains("landit-manual-20260101-000000.sqlite.partial-journal"))
    #expect(!files.contains("landit-manual-20260101-000000.sqlite.partial-wal"))
    #expect(files.contains("landit-manual-20260101-000001.sqlite.partial"))
    #expect(!files.contains(".staging-OLD.sqlite"))
    #expect(files.contains(".staging-INFLIGHT.sqlite"))
}

@Test func createBackupPrunesToSeven() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    let clock = Recorder<Date>(Date(timeIntervalSince1970: 1_800_000_000))
    let manager = env.manager(now: { clock.value })
    for _ in 0..<9 {
        _ = try await manager.createBackup(kind: .scheduled)
        clock.update { $0 = $0.addingTimeInterval(86_400) }
    }
    let listed = try await manager.listBackups()
    #expect(listed.count == 7)
}

// MARK: - 3. Round trip

@Test func restoreRoundTripsAndKeepsSafetyBackupOfMutatedState() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["a", "b"])
    let manager = env.manager()
    let backup = try await manager.createBackup(kind: .manual)

    try env.insertContacts(["c", "d", "e"])
    let outcome = try await manager.restore(backup, quiesce: noQuiesce())

    guard case let .committed(safety, warnings) = outcome else { return }
    #expect(warnings.isEmpty)
    #expect(try env.contactIDs() == ["a", "b"])
    #expect(safety.kind == .preRestore)
    let safetyIDs = try await DatabaseQueue(path: safety.url.path).read {
        try String.fetchAll($0, sql: "SELECT id FROM contacts ORDER BY id")
    }
    #expect(safetyIDs == ["a", "b", "c", "d", "e"])
    #expect(!env.files().contains { $0.hasPrefix(".staging-") })
    #expect(env.hooks.read { $0.lastCleanupError } == nil)
    let integrity = try await env.pool.read { try AppDatabase.integrityCheckRows($0) }
    #expect(integrity == ["ok"])
}

// MARK: - 4/5. Rejections

@Test func restoreRejectsNewerSchemaWithoutTouchingLiveDB() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["a"])
    let manager = env.manager()
    let backup = try await manager.createBackup(kind: .manual)
    try await DatabaseQueue(path: backup.url.path).write { db in
        try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99_from_the_future')")
    }
    try env.insertContacts(["b"])
    let before = try env.liveSHA()
    let quiesced = Recorder(false)

    await expectRestoreError({ $0 == .newerSchema }) {
        _ = try await manager.restore(backup, quiesce: { quiesced.update { $0 = true } })
    }
    #expect(!quiesced.value)
    #expect(try env.liveSHA() == before)
    #expect(!env.files().contains { $0.contains("preRestore") || $0.hasPrefix(".staging-") })
}

@Test func restoreRejectsTruncatedAndNonSQLiteFiles() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts((0..<200).map { "c\($0)" })
    let manager = env.manager()
    let good = try await manager.createBackup(kind: .manual)

    let truncatedURL = env.backups.appendingPathComponent("landit-manual-20200101-000000.sqlite")
    let data = try Data(contentsOf: good.url)
    try data.prefix(data.count / 2).write(to: truncatedURL)
    let junkURL = env.backups.appendingPathComponent("landit-manual-20200101-000001.sqlite")
    try Data(repeating: 0x42, count: 8192).write(to: junkURL)

    for url in [truncatedURL, junkURL] {
        let info = try #require(BackupInfo.parse(url: url))
        await expectRestoreError({ if case .corruptBackup = $0 { return true }; return false }) {
            _ = try await manager.restore(info, quiesce: noQuiesce())
        }
    }
    #expect(!env.files().contains { $0.hasPrefix(".staging-") })
}

@Test func validateReportsEmptyFileAsNotLanditBackup() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try FileManager.default.createDirectory(at: env.backups, withIntermediateDirectories: true)
    let url = env.backups.appendingPathComponent("landit-manual-20200101-000000.sqlite")
    _ = try DatabaseQueue(path: url.path)  // empty, valid SQLite
    let info = try #require(BackupInfo.parse(url: url))
    await expectRestoreError({ $0 == .notLanditBackup }) {
        _ = try await env.manager().validate(info)
    }
}

// MARK: - 6. Older backup

@Test func olderV7BackupRestoresIntoV14() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try FileManager.default.createDirectory(at: env.backups, withIntermediateDirectories: true)
    let url = env.backups.appendingPathComponent("landit-manual-20200101-000000.sqlite")
    try MigrationFixture.make(at: url.path, upTo: "v7_fix_prepnotes_nullable_appid", seed: MigrationFixture.seedV7)
    let info = try #require(BackupInfo.parse(url: url))
    let manager = env.manager()

    let validated = try await manager.validate(info)
    #expect(validated.appliedMigrations == 7)
    #expect(validated.needsMigration)

    _ = try await manager.restore(info, quiesce: noQuiesce())
    let (applied, apps, offers) = try await env.pool.read { db in
        (try AppDatabase.makeMigrator().completedMigrations(db),
         try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM applications"),
         try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM offers"))
    }
    #expect(applied == MigrationFixture.allIdentifiers)
    #expect(apps == 3)
    #expect(offers == 2)
    // The source backup itself is untouched (still v7).
    let backupApplied = try await DatabaseQueue(path: url.path).read { try AppDatabase.makeMigrator().completedMigrations($0) }
    #expect(backupApplied.count == 7)
}

// MARK: - 7. Forward-migration failure

private func makeV7BackupWithForeignKeyViolation(_ env: BackupTestEnv) throws -> BackupInfo {
    try FileManager.default.createDirectory(at: env.backups, withIntermediateDirectories: true)
    let url = env.backups.appendingPathComponent("landit-manual-20200101-000000.sqlite")
    try MigrationFixture.make(at: url.path, upTo: "v7_fix_prepnotes_nullable_appid", seed: MigrationFixture.seedV7)
    // documents/prepNotes lost their FK in v4/v7, so the orphan goes into a
    // table that still references applications at v7.
    let queue = try DatabaseQueue(path: url.path)
    try queue.writeWithoutTransaction { db in
        try db.execute(sql: "PRAGMA foreign_keys = OFF")
        try db.execute(sql: """
            INSERT INTO interviewSessions
              (id, date, durationSeconds, interviewType, difficulty, overallScore,
               categoryScores, summary, applicationId, aiProvider, aiModel)
            VALUES ('orphan', '2026-01-01', 1, 'x', 'x', 1, '[]', 'x', 'missing-app', 'x', 'x')
            """)
        try db.execute(sql: "PRAGMA foreign_keys = ON")
    }
    try queue.close()
    return try #require(BackupInfo.parse(url: url))
}

@Test(arguments: [false, true])
func forwardMigrationFailureLeavesLiveDBUnchanged(skipPrecheck: Bool) async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["live-1", "live-2"])
    let info = try makeV7BackupWithForeignKeyViolation(env)
    env.hooks.update { $0.skipForeignKeyPrecheck = skipPrecheck }
    let before = try env.liveSHA()
    let quiesced = Recorder(false)

    await expectRestoreError({ error in
        switch error {
        case .foreignKeyViolations: return !skipPrecheck
        case .migrationFailed: return skipPrecheck
        default: return false
        }
    }) {
        _ = try await env.manager().restore(info, quiesce: { quiesced.update { $0 = true } })
    }

    #expect(try env.liveSHA() == before)
    #expect(!quiesced.value)
    #expect(!env.files().contains { $0.contains("preRestore") || $0.hasPrefix(".staging-") })
}

// MARK: - 8. Concurrent writes

@Test func restoreUnderConcurrentWritesRejectsLateWritesCleanly() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["base-1", "base-2"])
    let manager = env.manager()
    let backup = try await manager.createBackup(kind: .manual)

    let stop = Recorder(false)
    let unexpected = Recorder<[String]>([])
    let rejected = Recorder(0)
    let pool = env.pool
    let writer = Task.detached {
        var n = 0
        while !stop.value {
            n += 1
            let id = "loop-\(n)"
            do {
                try await pool.write { db in
                    try db.execute(sql: "INSERT INTO contacts (id, name) VALUES (?, 'loop')", arguments: [id])
                }
            } catch {
                if isWriteRejected(error) {
                    rejected.update { $0 += 1 }
                } else {
                    unexpected.update { $0.append(String(describing: error)) }
                }
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
    try await Task.sleep(for: .milliseconds(50))
    let outcome = try await manager.restore(backup, quiesce: noQuiesce())
    try await Task.sleep(for: .milliseconds(50))
    stop.update { $0 = true }
    await writer.value

    guard case .committed = outcome else { return }
    #expect(unexpected.value.isEmpty, "Unexpected errors: \(unexpected.value)")
    #expect(rejected.value > 0)
    let ids = try env.contactIDs()
    #expect(ids == ["base-1", "base-2"])
    let check = try await env.pool.read { try AppDatabase.quickCheckRows($0) }
    #expect(check == ["ok"])
}

// MARK: - 9. Gate

@Test func concurrentBackupAndRestoreBothComplete() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["a"])
    let manager = env.manager()
    let backup = try await manager.createBackup(kind: .manual)

    let done = try await finishes(within: 10) {
        async let created = manager.createBackup(kind: .manual)
        async let restored = manager.restore(backup, quiesce: { })
        return (try await created.kind, try await restored)
    }
    #expect(done?.0 == .manual)
    let gateHeld = await env.gate.isHeld
    #expect(!gateHeld)
}

// MARK: - 11. Gate released on errors

@Test func gateIsReleasedAfterErrorsInsideTheLock() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    let manager = env.manager()
    try FileManager.default.createDirectory(at: env.backups, withIntermediateDirectories: true)
    let junk = env.backups.appendingPathComponent("landit-manual-20200101-000000.sqlite")
    try Data(repeating: 1, count: 4096).write(to: junk)
    let junkInfo = try #require(BackupInfo.parse(url: junk))

    await expectRestoreError({ if case .corruptBackup = $0 { return true }; return false }) {
        _ = try await manager.restore(junkInfo, quiesce: noQuiesce())
    }
    let first = try await finishes(within: 10) { try await manager.createBackup(kind: .manual) }
    #expect(first != nil)

    let good = try #require(first)
    await expectRestoreError({ $0 == .busy("discovery") }) {
        _ = try await manager.restore(good, quiesce: { throw RestoreError.busy("discovery") })
    }
    let second = try await finishes(within: 10) { try await manager.createBackup(kind: .manual) }
    #expect(second != nil)
    #expect(!env.files().contains { $0.hasPrefix(".staging-") })
}

// MARK: - 12. Write barrier

@Test func writesAfterRestoreAreRejectedEvenAfterReadOnlyReset() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["a"])
    let manager = env.manager()
    let backup = try await manager.createBackup(kind: .manual)
    _ = try await manager.restore(backup, quiesce: noQuiesce())

    func attemptWrite() -> (any Error)? {
        do {
            try env.pool.write { try $0.execute(sql: "INSERT INTO contacts (id, name) VALUES ('late', 'x')") }
            return nil
        } catch {
            return error
        }
    }

    // a. Plain write.
    let first = attemptWrite()
    #expect(first.map(isWriteRejected) == true)

    // b. GRDB's read-only scope ends with `PRAGMA query_only = 0` on the
    // writer; a ValueObservation does the same. The observer layer holds.
    try await env.pool.writeWithoutTransaction { db in try db.readOnly { } }
    let observation = ValueObservation.tracking { db in
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM contacts") ?? 0
    }
    let observed = Recorder(false)
    let cancellable = observation.start(
        in: env.pool,
        scheduling: .async(onQueue: DispatchQueue(label: "test.observation")),
        onError: { _ in },
        onChange: { _ in observed.update { $0 = true } }
    )
    for _ in 0..<100 where !observed.value { try await Task.sleep(for: .milliseconds(20)) }
    cancellable.cancel()
    #expect(observed.value)
    let queryOnly = try await env.pool.writeWithoutTransaction { try Int.fetchOne($0, sql: "PRAGMA query_only") }
    #expect(queryOnly == 0, "precondition: GRDB reset the pragma layer")

    let second = attemptWrite()
    #expect(second.map(isWriteRejected) == true)
    if let second { #expect((second as? RestoreError) == .restoreInProgress) }
    #expect(try env.contactIDs() == ["a"])
}

@Test func backupIntoArmedConnectionSucceeds() throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["live"])

    let sourcePath = env.root.appendingPathComponent("source.sqlite").path
    let source = try DatabaseQueue(path: sourcePath, configuration: AppDatabase.makeConfiguration())
    try AppDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false).migrate(source)
    try source.write { try $0.execute(sql: "INSERT INTO contacts (id, name) VALUES ('from-source', 'x')") }

    let barrier = RestoreBarrier()
    try env.pool.writeWithoutTransaction { db in
        try db.armRestoreBarrier(barrier)
        // Both layers armed: the backup still commits (btree-level commit
        // bypasses the commit hook and the VDBE query_only check).
        try source.read { from in try from.backup(to: db) }
        try db.armRestoreBarrier(barrier)
    }
    #expect(try env.contactIDs() == ["from-source"])
    #expect(throws: (any Error).self) {
        try env.pool.write { try $0.execute(sql: "INSERT INTO contacts (id, name) VALUES ('late', 'x')") }
    }
    try source.close()
}

@Test func safetyBackupFailureDisarmsBarrierAndLeavesLiveDBWritable() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["a"])
    let manager = env.manager()
    let backup = try await manager.createBackup(kind: .manual)
    try env.insertContacts(["b"])
    env.hooks.update { $0.failSafetyBackup = true }

    await expectRestoreError({ if case .safetyBackupFailed = $0 { return true }; return false }) {
        _ = try await manager.restore(backup, quiesce: noQuiesce())
    }
    try env.insertContacts(["c"])
    #expect(try env.contactIDs() == ["a", "b", "c"])
    #expect(!env.files().contains { $0.hasPrefix(".staging-") })
}

// MARK: - 13. Old backup mtime

@Test func restoreOfOldBackupFileKeepsItsStagingCopy() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["a"])
    let manager = env.manager()
    let backup = try await manager.createBackup(kind: .manual)
    try FileManager.default.setAttributes(
        [.modificationDate: Date().addingTimeInterval(-2 * 86_400)],
        ofItemAtPath: backup.url.path
    )
    try env.insertContacts(["b"])

    let outcome = try await manager.restore(backup, quiesce: noQuiesce())
    guard case let .committed(safety, warnings) = outcome else { return }
    #expect(warnings.isEmpty)
    #expect(FileManager.default.fileExists(atPath: safety.url.path))
    #expect(!env.files().contains { $0.hasPrefix(".staging-") })
    #expect(env.hooks.read { $0.lastCleanupError } == nil)
    #expect(try env.contactIDs() == ["a"])
}

// MARK: - 14. Post-commit failures are outcomes

@Test func postCommitProblemsAreReturnedNotThrown() async throws {
    let env = try BackupTestEnv()
    defer { env.cleanup() }
    try env.insertContacts(["a"])
    let manager = env.manager()
    let backup = try await manager.createBackup(kind: .manual)
    env.hooks.update {
        $0.failStagingCleanup = true
        $0.postCommitQuickCheckOverride = ["row 1 missing from index"]
    }

    let outcome = try await manager.restore(backup, quiesce: noQuiesce())
    guard case let .committed(_, warnings) = outcome else { return }
    #expect(warnings == ["row 1 missing from index"])
    #expect(env.hooks.read { $0.lastCleanupError } != nil)
}

// MARK: - 10. Pre-migration backup

@Test func preMigrationBackupSnapshotsOlderSchemaWithQuickCheck() throws {
    let dir = try MigrationFixture.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("landit.sqlite").path
    try MigrationFixture.make(at: path, upTo: "v7_fix_prepnotes_nullable_appid", seed: MigrationFixture.seedV7)
    let backups = dir.appendingPathComponent("Backups", isDirectory: true)

    let pool = try DatabasePool(path: path, configuration: AppDatabase.makeConfiguration())
    let info = try #require(AppDatabase.preMigrationBackupIfNeeded(pool: pool, directory: backups))
    #expect(info.kind == .preMigration)
    #expect(info.verification == .quick)
    let applied = try DatabaseQueue(path: info.url.path).read { try AppDatabase.makeMigrator().completedMigrations($0) }
    #expect(applied.count == 7)

    // Once migrated to the latest schema, no further pre-migration backup.
    _ = try AppDatabase(pool)
    #expect(AppDatabase.preMigrationBackupIfNeeded(pool: pool, directory: backups) == nil)
    let files = try FileManager.default.contentsOfDirectory(atPath: backups.path)
    #expect(files == [info.fileName])
    try pool.close()
}

@Test func preMigrationBackupSkipsFreshDatabase() throws {
    let dir = try MigrationFixture.tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let pool = try DatabasePool(path: dir.appendingPathComponent("landit.sqlite").path)
    let backups = dir.appendingPathComponent("Backups", isDirectory: true)
    #expect(AppDatabase.preMigrationBackupIfNeeded(pool: pool, directory: backups) == nil)
    #expect(!FileManager.default.fileExists(atPath: backups.path))
    try pool.close()
}

// MARK: - Scheduler cadence

@Test func scheduledBackupIsDueAtMostOncePerDay() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(BackgroundScheduler.isBackupDue(lastBackupAt: nil, now: now))
    #expect(!BackgroundScheduler.isBackupDue(lastBackupAt: now.addingTimeInterval(-3600), now: now))
    #expect(!BackgroundScheduler.isBackupDue(lastBackupAt: now.addingTimeInterval(-23 * 3600), now: now))
    #expect(BackgroundScheduler.isBackupDue(lastBackupAt: now.addingTimeInterval(-24 * 3600), now: now))
    #expect(BackgroundScheduler.isBackupDue(lastBackupAt: now.addingTimeInterval(3600), now: now))
}

@Test func overdueBackupStartsSoonerAfterLaunch() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(BackgroundScheduler.initialBackupDelay(lastBackupAt: nil, now: now) == .seconds(15))
    #expect(BackgroundScheduler.initialBackupDelay(lastBackupAt: now.addingTimeInterval(-25 * 3600), now: now) == .seconds(15))
    #expect(BackgroundScheduler.initialBackupDelay(lastBackupAt: now.addingTimeInterval(-3600), now: now) == .seconds(90))
}
