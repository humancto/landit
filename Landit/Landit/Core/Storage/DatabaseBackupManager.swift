import Foundation
import GRDB
import os

// MARK: - Types

enum BackupKind: String, Sendable, CaseIterable {
    case scheduled
    case manual
    case preRestore
    case preMigration

    var displayName: String {
        switch self {
        case .scheduled: return "Scheduled"
        case .manual: return "Manual"
        case .preRestore: return "Before restore"
        case .preMigration: return "Before upgrade"
        }
    }
}

/// How thoroughly a freshly written backup was checked.
enum BackupVerification: String, Sendable {
    /// `PRAGMA integrity_check` (full; used for scheduled/manual/pre-restore).
    case full
    /// `PRAGMA quick_check` (used on the launch path before a migration).
    case quick
}

struct BackupInfo: Sendable, Equatable, Identifiable, Hashable {
    let url: URL
    let kind: BackupKind
    /// Timestamp encoded in the filename (UTC, second precision).
    let date: Date
    /// Same-second tie breaker from the filename (`-2`, `-3`, …); 1 if absent.
    let counter: Int
    let sizeBytes: Int64
    /// Set only on a backup created in this process.
    let verification: BackupVerification?

    var id: String { url.lastPathComponent }
    var fileName: String { url.lastPathComponent }

    static func makeFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }

    /// Parses a backup filename. Names that don't match are not backups and
    /// are ignored by list and prune (never deleted).
    static func parse(url: URL, sizeBytes: Int64 = 0, verification: BackupVerification? = nil) -> BackupInfo? {
        let pattern = #/^landit-(scheduled|manual|preRestore|preMigration)-(\d{8}-\d{6})(?:-(\d+))?\.sqlite$/#
        guard let match = url.lastPathComponent.wholeMatch(of: pattern),
              let kind = BackupKind(rawValue: String(match.1)),
              let date = makeFormatter().date(from: String(match.2))
        else { return nil }
        let counter = match.3.flatMap { Int($0) } ?? 1
        return BackupInfo(url: url, kind: kind, date: date, counter: counter, sizeBytes: sizeBytes, verification: verification)
    }

    /// Newest first.
    static func newestFirst(_ lhs: BackupInfo, _ rhs: BackupInfo) -> Bool {
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        return lhs.counter > rhs.counter
    }
}

/// Result of validating a backup on a staging copy.
struct ValidatedBackup: Sendable, Equatable {
    let info: BackupInfo
    let appliedMigrations: Int
    let needsMigration: Bool
}

enum RestoreOutcome: Sendable, Equatable {
    /// The live database now holds the backup. Always followed by quitting.
    case committed(safetyBackup: BackupInfo, postCommitWarnings: [String])
}

/// Errors from backup/restore. Every restore error is thrown **before** the
/// live database changed.
enum RestoreError: Error, LocalizedError, Sendable, Equatable {
    case restoreInProgress
    case insufficientSpace(required: Int64, available: Int64)
    case journalModeNotReset
    case verificationFailed([String])
    case corruptBackup(String)
    case notLanditBackup
    case newerSchema
    case foreignKeyViolations(Int)
    case migrationFailed(String)
    case busy(String)
    case safetyBackupFailed(String)
    case commitFailed(String, safetyBackup: BackupInfo)

    var errorDescription: String? {
        switch self {
        case .restoreInProgress:
            return "A restore is in progress"
        case let .insufficientSpace(required, available):
            let fmt = ByteCountFormatter()
            return "Not enough disk space for a backup (needs \(fmt.string(fromByteCount: required)), \(fmt.string(fromByteCount: available)) available)"
        case .journalModeNotReset:
            return "The backup file could not be finalized"
        case let .verificationFailed(rows):
            return "The backup failed its integrity check: \(rows.first ?? "unknown error")"
        case let .corruptBackup(detail):
            return "This backup is damaged or not a database (\(detail))"
        case .notLanditBackup:
            return "This file is not a Landit backup"
        case .newerSchema:
            return "This backup was made by a newer version of Landit"
        case let .foreignKeyViolations(count):
            return "This backup has \(count) broken record link(s) and can't be restored"
        case let .migrationFailed(detail):
            return "This backup couldn't be upgraded to the current format (\(detail))"
        case let .busy(reason):
            return "Wait for \(reason) to finish"
        case let .safetyBackupFailed(detail):
            return "Couldn't back up your current data first (\(detail))"
        case let .commitFailed(detail, _):
            return "The restore couldn't be applied (\(detail))"
        }
    }

    /// The safety backup taken before a failed commit, if any.
    var safetyBackup: BackupInfo? {
        if case let .commitFailed(_, backup) = self { return backup }
        return nil
    }
}

/// Test-only switches. Production passes `nil`.
final class BackupTestHooks: Sendable {
    struct State {
        var skipForeignKeyPrecheck = false
        var failSafetyBackup = false
        var failStagingCleanup = false
        var postCommitQuickCheckOverride: [String]?
        var lastCleanupError: String?
    }

    let state = OSAllocatedUnfairLock(initialState: State())

    init() {}

    func read<T: Sendable>(_ body: @Sendable (State) -> T) -> T {
        state.withLock { body($0) }
    }

    func update(_ body: @Sendable (inout State) -> Void) {
        state.withLock { body(&$0) }
    }
}

// MARK: - Manager

/// Creates, lists, prunes, validates and restores local SQLite backups.
///
/// Public methods are `async`, serialized through a `BackupGate` (the
/// process-wide `sharedGate` unless one is injected, e.g. per test), and run their file/SQLite work in `Task.detached` so the
/// main actor is never blocked. Workers (`_`-prefixed) are synchronous and
/// unlocked; only call them directly when nothing else can reach the
/// database yet (the pre-migration backup at launch).
struct DatabaseBackupManager: Sendable {
    static let sharedGate = BackupGate()
    static let defaultKeep = 7
    static let defaultKeepSafety = 3
    static let strayAge: TimeInterval = 3600

    private static let logger = Logger(subsystem: "com.landit.app", category: "Backup")

    let dbWriter: any DatabaseWriter
    let directory: URL
    let keep: Int
    let keepSafety: Int
    let now: @Sendable () -> Date
    let hooks: BackupTestHooks?
    let gate: BackupGate

    init(
        dbWriter: any DatabaseWriter,
        directory: URL,
        keep: Int = DatabaseBackupManager.defaultKeep,
        keepSafety: Int = DatabaseBackupManager.defaultKeepSafety,
        now: @escaping @Sendable () -> Date = { Date() },
        hooks: BackupTestHooks? = nil,
        gate: BackupGate = DatabaseBackupManager.sharedGate
    ) {
        self.dbWriter = dbWriter
        self.directory = directory
        self.keep = keep
        self.keepSafety = keepSafety
        self.now = now
        self.hooks = hooks
        self.gate = gate
    }

    /// Manager for the app's live database and `Backups/` directory.
    static func live() throws -> DatabaseBackupManager {
        DatabaseBackupManager(dbWriter: AppDatabase.shared.dbWriter, directory: try AppDatabase.backupsDirectoryURL())
    }

    // MARK: Public API

    func createBackup(kind: BackupKind) async throws -> BackupInfo {
        try await gate.withLock {
            try await Task.detached { try self._createBackup(kind: kind) }.value
        }
    }

    func listBackups() async throws -> [BackupInfo] {
        try await gate.withLock {
            try await Task.detached { try self._listBackups() }.value
        }
    }

    /// Validates `backup` on a throwaway staging copy (integrity, schema,
    /// foreign keys, forward migration). The live database is not touched.
    func validate(_ backup: BackupInfo) async throws -> ValidatedBackup {
        try await gate.withLock {
            try await Task.detached {
                let staged = try self._prepareStaging(backup)
                self._discardStaging(staged)
                return ValidatedBackup(info: backup, appliedMigrations: staged.originalMigrations, needsMigration: staged.neededMigration)
            }.value
        }
    }

    /// Restores `backup` into the live database.
    ///
    /// Order: validate + migrate a staging copy → `quiesce` → arm the write
    /// barrier → safety backup → single atomic `sqlite3_backup` commit. A
    /// thrown error always means the live data is unchanged. A returned
    /// outcome means the live data was replaced and the app must quit; the
    /// barrier stays armed until then.
    func restore(
        _ backup: BackupInfo,
        quiesce: @escaping @Sendable () async throws -> Void
    ) async throws -> RestoreOutcome {
        try await gate.withLock {
            let staged = try await Task.detached { try self._prepareStaging(backup) }.value
            do {
                try await quiesce()
            } catch {
                self._discardStaging(staged)
                throw error
            }
            return try await Task.detached { try self._commit(staged) }.value
        }
    }

    // MARK: Create

    func _createBackup(
        kind: BackupKind,
        verification: BackupVerification = .full,
        prune: Bool = true
    ) throws -> BackupInfo {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        try checkDiskSpace()

        let finalURL = nextBackupURL(kind: kind)
        let partial = finalURL.path + ".partial"
        var dest: DatabaseQueue?
        var reopened: DatabaseQueue?

        func cleanup() {
            try? dest?.close()
            try? reopened?.close()
            for suffix in ["", "-journal", "-wal", "-shm"] {
                try? fm.removeItem(atPath: partial + suffix)
            }
        }

        do {
            guard fm.createFile(atPath: partial, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            dest = try DatabaseQueue(path: partial)
            try dbWriter.backup(to: dest!)

            // Journal-mode reset. Page 1 was copied verbatim from the WAL-mode
            // source, so the header says WAL while this connection's pager
            // thinks DELETE. Close and reopen so SQLite opens it in WAL mode,
            // then make a real WAL → DELETE transition, which rewrites header
            // bytes 18/19 and removes the -wal file.
            try dest!.close()
            dest = nil

            let queue = try DatabaseQueue(path: partial)
            reopened = queue
            let mode = try queue.writeWithoutTransaction { db in
                try String.fetchOne(db, sql: "PRAGMA journal_mode=DELETE")
            }
            guard mode?.lowercased() == "delete" else { throw RestoreError.journalModeNotReset }

            let rows: [String] = try queue.read { db in
                switch verification {
                case .full: return try AppDatabase.integrityCheckRows(db)
                case .quick: return try AppDatabase.quickCheckRows(db)
                }
            }
            guard rows == ["ok"] else { throw RestoreError.verificationFailed(rows) }
            try queue.close()
            reopened = nil

            // SQLite leaves the (now unused) -shm index behind after leaving
            // WAL mode. With no connection open, no -wal file and a
            // rollback-journal header it holds nothing, so remove it.
            if Self.headerIsRollbackJournal(path: partial), !fm.fileExists(atPath: partial + "-wal") {
                try? fm.removeItem(atPath: partial + "-shm")
            }

            guard Self.headerIsRollbackJournal(path: partial),
                  !["-wal", "-shm", "-journal"].contains(where: { fm.fileExists(atPath: partial + $0) })
            else { throw RestoreError.journalModeNotReset }

            try fm.moveItem(atPath: partial, toPath: finalURL.path)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: finalURL.path)
        } catch {
            cleanup()
            Self.logger.error("Backup (\(kind.rawValue, privacy: .public)) failed: code \((error as NSError).code)")
            throw error
        }

        let size = ((try? fm.attributesOfItem(atPath: finalURL.path))?[.size] as? Int64) ?? 0
        guard let info = BackupInfo.parse(url: finalURL, sizeBytes: size, verification: verification) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        if prune { _prune(excluding: []) }
        Self.logger.info("Backup created: \(info.fileName, privacy: .private)")
        return info
    }

    /// Header bytes 18 and 19 (file format write/read version) are 1 for a
    /// rollback-journal database and 2 for WAL.
    static func headerIsRollbackJournal(path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 20), header.count == 20 else { return false }
        return header[18] == 1 && header[19] == 1
    }

    private func checkDiskSpace() throws {
        let fm = FileManager.default
        let livePath = dbWriter.path
        var liveSize: Int64 = 0
        for suffix in ["", "-wal"] {
            if let size = (try? fm.attributesOfItem(atPath: livePath + suffix))?[.size] as? Int64 {
                liveSize += size
            }
        }
        let required = liveSize * 2
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let available = values?.volumeAvailableCapacityForImportantUsage, available < required {
            throw RestoreError.insufficientSpace(required: required, available: available)
        }
    }

    private func nextBackupURL(kind: BackupKind) -> URL {
        let stamp = BackupInfo.makeFormatter().string(from: now())
        let base = "landit-\(kind.rawValue)-\(stamp)"
        let fm = FileManager.default
        var counter = 1
        while true {
            let name = counter == 1 ? "\(base).sqlite" : "\(base)-\(counter).sqlite"
            let url = directory.appendingPathComponent(name)
            if !fm.fileExists(atPath: url.path), !fm.fileExists(atPath: url.path + ".partial") {
                return url
            }
            counter += 1
        }
    }

    // MARK: List / prune

    func _listBackups() throws -> [BackupInfo] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return [] }
        let urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        return urls.compactMap { url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init) ?? 0
            return BackupInfo.parse(url: url, sizeBytes: size)
        }
        .sorted(by: BackupInfo.newestFirst)
    }

    /// Keeps the newest `keep` scheduled+manual backups and the newest
    /// `keepSafety` of each safety kind; deletes stray partial/staging files
    /// older than one hour except those in `excluding`.
    func _prune(excluding: Set<String>) {
        let fm = FileManager.default
        guard let all = try? _listBackups() else { return }
        let regular = all.filter { $0.kind == .scheduled || $0.kind == .manual }
        let preRestore = all.filter { $0.kind == .preRestore }
        let preMigration = all.filter { $0.kind == .preMigration }
        let doomed = Array(regular.dropFirst(keep))
            + Array(preRestore.dropFirst(keepSafety))
            + Array(preMigration.dropFirst(keepSafety))
        for info in doomed where !excluding.contains(info.url.path) {
            do {
                try fm.removeItem(at: info.url)
            } catch {
                Self.logger.error("Prune failed for \(info.fileName, privacy: .private): code \((error as NSError).code)")
            }
        }

        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        let cutoff = now().addingTimeInterval(-Self.strayAge)
        for name in names where Self.isStray(name) {
            let path = directory.appendingPathComponent(name).path
            guard !excluding.contains(path),
                  let modified = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                  modified < cutoff
            else { continue }
            try? fm.removeItem(atPath: path)
        }
    }

    static func isStray(_ name: String) -> Bool {
        let partialSuffixes = [".partial", ".partial-journal", ".partial-wal", ".partial-shm"]
        if name.hasPrefix("landit-"), partialSuffixes.contains(where: { name.hasSuffix($0) }) { return true }
        if name.hasPrefix(".staging-"), name.hasSuffix(".sqlite") || name.hasSuffix(".sqlite-journal") { return true }
        return false
    }

    // MARK: Staging

    struct Staged: Sendable {
        let queue: DatabaseQueue
        let url: URL
        let originalMigrations: Int
        let neededMigration: Bool
    }

    func _prepareStaging(_ backup: BackupInfo) throws -> Staged {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stagingURL = directory.appendingPathComponent(".staging-\(UUID().uuidString).sqlite")
        try fm.copyItem(at: backup.url, to: stagingURL)

        var queue: DatabaseQueue?
        func fail(_ error: Error) -> Error {
            try? queue?.close()
            try? fm.removeItem(at: stagingURL)
            try? fm.removeItem(atPath: stagingURL.path + "-journal")
            return error
        }

        do {
            // copyItem preserves the source mtime; reset it so the stray
            // prune never mistakes an in-flight staging copy for an old one.
            try fm.setAttributes([.posixPermissions: 0o600, .modificationDate: now()], ofItemAtPath: stagingURL.path)

            do {
                queue = try DatabaseQueue(path: stagingURL.path, configuration: AppDatabase.makeConfiguration())
                let rows = try queue!.read { try AppDatabase.integrityCheckRows($0) }
                guard rows == ["ok"] else { throw RestoreError.corruptBackup(rows.first ?? "integrity check failed") }
            } catch let error as RestoreError {
                throw error
            } catch {
                throw RestoreError.corruptBackup(error.localizedDescription)
            }
            let staging = queue!

            let migrator = AppDatabase.makeMigrator(eraseDatabaseOnSchemaChange: false)
            let (applied, superseded, violations): (Int, Bool, Int) = try staging.read { db in
                guard try db.tableExists("grdb_migrations") else { return (0, false, 0) }
                let applied = try migrator.appliedIdentifiers(db).count
                guard applied > 0 else { return (0, false, 0) }
                let superseded = try migrator.hasBeenSuperseded(db)
                let violations = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").count
                return (applied, superseded, violations)
            }
            guard applied > 0 else { throw RestoreError.notLanditBackup }
            guard !superseded else { throw RestoreError.newerSchema }
            let skipPrecheck = hooks?.read { $0.skipForeignKeyPrecheck } ?? false
            if violations > 0, !skipPrecheck { throw RestoreError.foreignKeyViolations(violations) }

            let needed = try staging.read { try !migrator.hasCompletedMigrations($0) }
            do {
                try migrator.migrate(staging)
            } catch {
                throw RestoreError.migrationFailed(error.localizedDescription)
            }

            let (postRows, postViolations, complete): ([String], Int, Bool) = try staging.read { db in
                (try AppDatabase.integrityCheckRows(db),
                 try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").count,
                 try migrator.hasCompletedMigrations(db))
            }
            guard postRows == ["ok"] else { throw RestoreError.corruptBackup(postRows.first ?? "integrity check failed") }
            guard postViolations == 0 else { throw RestoreError.foreignKeyViolations(postViolations) }
            guard complete else { throw RestoreError.migrationFailed("migrations incomplete") }

            return Staged(queue: staging, url: stagingURL, originalMigrations: applied, neededMigration: needed)
        } catch {
            throw fail(error)
        }
    }

    /// Closes and deletes a staging copy. Never throws; failures are logged.
    @discardableResult
    func _discardStaging(_ staged: Staged) -> String? {
        let fm = FileManager.default
        var failure: String?
        do {
            if hooks?.read({ $0.failStagingCleanup }) == true {
                throw CocoaError(.fileWriteNoPermission)
            }
            try staged.queue.close()
            try fm.removeItem(at: staged.url)
            if fm.fileExists(atPath: staged.url.path + "-journal") {
                try fm.removeItem(atPath: staged.url.path + "-journal")
            }
        } catch {
            failure = error.localizedDescription
            Self.logger.error("Staging cleanup failed: code \((error as NSError).code)")
        }
        let recorded = failure
        hooks?.update { $0.lastCleanupError = recorded }
        return failure
    }

    // MARK: Commit

    func _commit(_ staged: Staged) throws -> RestoreOutcome {
        let barrier = RestoreBarrier()

        func disarm() {
            do {
                try dbWriter.writeWithoutTransaction { try $0.disarmRestoreBarrier(barrier) }
            } catch {
                Self.logger.error("Disarming restore barrier failed: code \((error as NSError).code)")
            }
        }

        // 5a. Arm the barrier. Serialized behind any in-flight write, so all
        // earlier commits land in the safety backup and all later ones fail.
        do {
            try dbWriter.writeWithoutTransaction { try $0.armRestoreBarrier(barrier) }
        } catch {
            _discardStaging(staged)
            throw RestoreError.safetyBackupFailed(error.localizedDescription)
        }

        // 5b. Safety backup of the current data (read-only on the live DB).
        let safety: BackupInfo
        do {
            if hooks?.read({ $0.failSafetyBackup }) == true {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            safety = try _createBackup(kind: .preRestore, verification: .full, prune: false)
        } catch {
            disarm()
            _discardStaging(staged)
            throw RestoreError.safetyBackupFailed(error.localizedDescription)
        }

        // 6. Point of no return: one sqlite3_backup step inside the writer's
        // exclusive access is one atomic write transaction on the live DB.
        do {
            try dbWriter.writeWithoutTransaction { db in
                try staged.queue.read { from in try from.backup(to: db) }
                try db.armRestoreBarrier(barrier)
            }
        } catch {
            disarm()
            _discardStaging(staged)
            throw RestoreError.commitFailed(error.localizedDescription, safetyBackup: safety)
        }

        // 7. Post-commit: best effort, never throws.
        let checkRows: [String]
        if let override = hooks?.read({ $0.postCommitQuickCheckOverride }) {
            checkRows = override
        } else {
            checkRows = (try? dbWriter.read { try AppDatabase.quickCheckRows($0) }) ?? ["quick_check could not run"]
        }
        let warnings = checkRows.filter { $0 != "ok" }
        _discardStaging(staged)
        Self.logger.info("Restore committed; safety backup \(safety.fileName, privacy: .private)")
        return .committed(safetyBackup: safety, postCommitWarnings: warnings)
    }
}
