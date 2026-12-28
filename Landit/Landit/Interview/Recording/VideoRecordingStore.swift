import Foundation
import GRDB
import os

/// GRDB-backed store for VideoRecording persistence.
/// All methods are isolated to the actor — callers dispatch to it via `await`.
actor VideoRecordingStore {
    private let database: AppDatabase
    private let logger = Logger(subsystem: "com.landit.app", category: "VideoRecordingStore")
    private var fileCleanupInProgress = false

    static let shared = VideoRecordingStore(database: AppDatabase.shared)

    init(database: AppDatabase) {
        self.database = database
    }

    // MARK: - Directory Management

    /// Creates the video/ and video/thumbs/ subdirectories under the recordings dir.
    /// Call once before first recording (e.g., from the capture engine).
    nonisolated static func prepareDirectories() {
        let logger = Logger(subsystem: "com.landit.app", category: "VideoRecordingStore")
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let videoDir = appSupport.appendingPathComponent("Landit/recordings/video", isDirectory: true)
        let thumbsDir = videoDir.appendingPathComponent("thumbs", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: videoDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: thumbsDir, withIntermediateDirectories: true)
        } catch {
            logger.error("Failed to create video recording directories: \(error)")
        }
    }

    // MARK: - Write

    func save(_ recording: VideoRecording) async throws {
        guard !fileCleanupInProgress else {
            throw RecordingStoreError.fileCleanupInProgress
        }

        var mutable = recording
        mutable.updatedAt = CachedFormatters.iso8601.string(from: Date())
        let r = mutable
        do {
            try await database.dbWriter.write { db in
                try r.save(db)
            }
        } catch {
            logger.error("VideoRecordingStore.save failed: \(error)")
            throw error
        }
    }

    func delete(id: String) async throws {
        do {
            _ = try await database.dbWriter.write { db in
                try VideoRecording.deleteOne(db, key: id)
            }
        } catch {
            logger.error("VideoRecordingStore.delete failed: \(error)")
            throw error
        }
    }

    func deleteAll() async throws {
        do {
            _ = try await database.dbWriter.write { db in
                try VideoRecording.deleteAll(db)
            }
        } catch {
            logger.error("VideoRecordingStore.deleteAll failed: \(error)")
            throw error
        }
    }

    // MARK: - Read

    func fetchAll() async throws -> [VideoRecording] {
        try await database.dbWriter.read { db in
            try VideoRecording
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }

    func fetchById(id: String) async throws -> VideoRecording? {
        try await database.dbWriter.read { db in
            try VideoRecording.fetchOne(db, key: id)
        }
    }

    func fetchByApplicationId(_ appId: String) async throws -> [VideoRecording] {
        try await database.dbWriter.read { db in
            try VideoRecording
                .filter(Column("applicationId") == appId)
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }

    /// Full-text search across title, tags, and transcript content.
    func search(query: String) async throws -> [VideoRecording] {
        let pattern = "%\(query)%"
        return try await database.dbWriter.read { db in
            try VideoRecording
                .filter(
                    Column("title").like(pattern) ||
                    Column("tags").like(pattern) ||
                    Column("transcriptJSON").like(pattern)
                )
                .order(Column("createdAt").desc)
                .fetchAll(db)
        }
    }

    /// Sum of all video file sizes in bytes.
    func totalSize() async throws -> Int64 {
        try await database.dbWriter.read { db in
            try Int64.fetchOne(db, sql: "SELECT COALESCE(SUM(fileSize), 0) FROM videoRecordings") ?? 0
        }
    }

    func count() async throws -> Int {
        try await database.dbWriter.read { db in
            try VideoRecording.fetchCount(db)
        }
    }

    // MARK: - Disk Cleanup

    /// Deletes DB row first (authoritative), then removes the video + thumbnail files.
    ///
    /// DB-first ordering (intentional divergence from RecordingStore which deletes file-first):
    /// an orphan file on disk is harmless and recoverable via disk cleanup, but an orphan DB row
    /// pointing to a missing file causes UI errors. Video files can be hundreds of MB, so file
    /// deletion is kept on the actor so a newer save cannot race with cleanup.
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
        try await delete(id: id)
        try await deleteFilesIfUnreferenced(recording: recording)
    }

    /// Removes all DB rows first, then cleans up files.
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
                try await deleteFilesIfUnreferenced(recording: recording)
            } catch {
                // The rows are already gone. A cleanup failure leaves a
                // reclaimable orphan but must not resurrect a database row.
                logger.warning("Could not clean up video files after deleteAll: \(error)")
            }
        }
    }

    private func deleteFilesIfUnreferenced(recording: VideoRecording) async throws {
        let references = try await database.dbWriter.read { db in
            let videoReferences = try VideoRecording
                .filter(Column("filePath") == recording.filePath)
                .fetchCount(db)
            let thumbnailReferences = try VideoRecording
                .filter(Column("thumbnailPath") == recording.thumbnailPath)
                .fetchCount(db)
            return (videoReferences, thumbnailReferences)
        }

        let fm = FileManager.default
        if references.0 == 0, let url = recording.videoURL {
            do {
                try fm.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {
                // Already cleaned up; this is a successful end state.
            }
        }
        if references.1 == 0, let url = recording.thumbnailURL {
            do {
                try fm.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {
                // Already cleaned up; this is a successful end state.
            }
        }
    }
}
