import Foundation
import GRDB
import os

enum RecordingStoreError: LocalizedError {
    case fileCleanupInProgress

    var errorDescription: String? {
        switch self {
        case .fileCleanupInProgress:
            return "Recording file cleanup is in progress"
        }
    }
}

/// GRDB-backed store for SessionRecording persistence.
/// All methods are isolated to the actor — callers dispatch to it via `await`.
actor RecordingStore {
    private let database: AppDatabase
    private let logger = Logger(subsystem: "com.landit.app", category: "RecordingStore")
    private var fileCleanupInProgress = false

    static let shared = RecordingStore(database: AppDatabase.shared)

    init(database: AppDatabase) {
        self.database = database
    }

    // MARK: - Write

    func save(_ recording: SessionRecording) async throws {
        guard !fileCleanupInProgress else {
            throw RecordingStoreError.fileCleanupInProgress
        }

        var mutable = recording
        mutable.updatedAt = CachedFormatters.iso8601.string(from: Date())
        let incoming = mutable
        do {
            try await database.dbWriter.write { db in
                // A live session has one transcription record. Reusing the
                // session key makes retries idempotent after an uncertain
                // commit instead of creating duplicate rows.
                var record = incoming
                if !record.sessionId.isEmpty,
                   let existing = try SessionRecording
                    .filter(Column("sessionId") == record.sessionId)
                    .fetchOne(db),
                   existing.id != record.id {
                    record.id = existing.id
                }
                try record.save(db)
            }
        } catch {
            logger.error("RecordingStore.save failed: \(error)")
            throw error
        }
    }

    func delete(id: String) async throws {
        do {
            _ = try await database.dbWriter.write { db in
                try SessionRecording.deleteOne(db, key: id)
            }
        } catch {
            logger.error("RecordingStore.delete failed: \(error)")
            throw error
        }
    }

    func deleteAll() async throws {
        do {
            _ = try await database.dbWriter.write { db in
                try SessionRecording.deleteAll(db)
            }
        } catch {
            logger.error("RecordingStore.deleteAll failed: \(error)")
            throw error
        }
    }

    // MARK: - Read

    func fetch(sessionId: String) async throws -> SessionRecording? {
        try await database.dbWriter.read { db in
            try SessionRecording
                .filter(Column("sessionId") == sessionId)
                .fetchOne(db)
        }
    }

    func fetchById(id: String) async throws -> SessionRecording? {
        try await database.dbWriter.read { db in
            try SessionRecording.fetchOne(db, key: id)
        }
    }

    func fetchAll() async throws -> [SessionRecording] {
        try await database.dbWriter.read { db in
            try SessionRecording
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }

    /// Full-text search across labels and transcriptJSON.
    func search(query: String) async throws -> [SessionRecording] {
        let pattern = "%\(query)%"
        return try await database.dbWriter.read { db in
            try SessionRecording
                .filter(
                    Column("labels").like(pattern) ||
                    Column("transcriptJSON").like(pattern)
                )
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }

    /// Sum of all audio file sizes in bytes.
    func totalRecordingSize() async throws -> Int64 {
        try await database.dbWriter.read { db in
            try Int64.fetchOne(db, sql: "SELECT COALESCE(SUM(fileSize), 0) FROM sessionRecordings") ?? 0
        }
    }

    func count() async throws -> Int {
        try await database.dbWriter.read { db in
            try SessionRecording.fetchCount(db)
        }
    }

    // MARK: - Disk cleanup

    /// Removes the audio file from disk. Does NOT delete the DB row.
    func deleteAudioFile(recording: SessionRecording) {
        guard let url = recording.audioURL else { return }
        do {
            try FileManager.default.removeItem(at: url)
            logger.info("Deleted audio file: \(url.lastPathComponent)")
        } catch {
            logger.warning("Could not delete audio file \(url.lastPathComponent): \(error)")
        }
    }

    /// Deletes DB row AND audio file.
    func deleteWithFile(id: String) async throws {
        guard !fileCleanupInProgress else {
            logger.warning("deleteWithFile skipped while cleanup is already in progress")
            return
        }

        fileCleanupInProgress = true
        defer { fileCleanupInProgress = false }

        guard let recording = try await fetchById(id: id) else {
            logger.warning("deleteWithFile called for non-existent id: \(id)")
            return
        }

        // Delete the authoritative metadata first. If the process stops
        // before file cleanup, the remaining orphan is harmless and can be
        // reclaimed; a row pointing at a missing file is not.
        try await delete(id: id)
        try await deleteAudioFileIfUnreferenced(recording: recording)
    }

    /// Removes all DB rows and their audio files.
    func deleteAllWithFiles() async throws {
        guard !fileCleanupInProgress else {
            logger.warning("deleteAllWithFiles skipped while cleanup is already in progress")
            return
        }

        fileCleanupInProgress = true
        defer { fileCleanupInProgress = false }

        let all = try await fetchAll()
        try await deleteAll()
        for recording in all {
            do {
                try await deleteAudioFileIfUnreferenced(recording: recording)
            } catch {
                // The rows are already gone. Keep the successful database
                // deletion authoritative and leave any cleanup failure as a
                // reclaimable orphan rather than reporting a phantom failure.
                logger.warning("Could not clean up audio file after deleteAll: \(error)")
            }
        }
    }

    /// Removes the file only when no remaining row references the same path.
    /// This prevents deleting a newer recording that reused an old path.
    private func deleteAudioFileIfUnreferenced(recording: SessionRecording) async throws {
        guard let url = recording.audioURL else { return }
        let referenceCount = try await database.dbWriter.read { db in
            try SessionRecording
                .filter(Column("audioPath") == recording.audioPath)
                .fetchCount(db)
        }
        guard referenceCount == 0 else {
            logger.info("Keeping shared audio file: \(url.lastPathComponent)")
            return
        }
        deleteAudioFile(recording: recording)
    }
}
