import Foundation
import Testing
@testable import Landit

// MARK: - Helpers

private func makeRecording(
    id: String = UUID().uuidString,
    sessionId: String = UUID().uuidString,
    audioPath: String = "test.m4a",
    duration: Double = 120,
    fileSize: Int64 = 1_048_576,
    labels: String = "",
    transcriptJSON: String = "[]",
    status: RecordingStatus = .complete
) -> SessionRecording {
    SessionRecording(
        id: id,
        sessionId: sessionId,
        audioPath: audioPath,
        duration: duration,
        fileSize: fileSize,
        transcriptJSON: transcriptJSON,
        analysisJSON: "{}",
        labels: labels,
        status: status
    )
}

// MARK: - Save and Fetch by sessionId

@Test func recordingStoreSaveAndFetchBySessionId() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let sessionId = "session-xyz-001"
    let recording = makeRecording(id: "rec-1", sessionId: sessionId, duration: 300, fileSize: 5_000_000)
    try await store.save(recording)

    let fetched = try await store.fetch(sessionId: sessionId)
    #expect(fetched != nil)
    #expect(fetched?.id == "rec-1")
    #expect(fetched?.sessionId == sessionId)
    #expect(fetched?.duration == 300)
    #expect(fetched?.fileSize == 5_000_000)
}

@Test func recordingStoreFetchBySessionIdReturnsNilWhenMissing() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let result = try await store.fetch(sessionId: "nonexistent-session")
    #expect(result == nil)
}

@Test func recordingStoreSaveUpdatesExistingRecord() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    var recording = makeRecording(id: "rec-upd", sessionId: "sess-upd", status: .recording)
    try await store.save(recording)

    recording.status = RecordingStatus.complete.rawValue
    recording.duration = 600
    try await store.save(recording)

    let fetched = try await store.fetch(sessionId: "sess-upd")
    #expect(fetched?.status == RecordingStatus.complete.rawValue)
    #expect(fetched?.duration == 600)
}

@Test func recordingStoreSaveIsIdempotentBySessionId() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    try await store.save(makeRecording(id: "rec-first", sessionId: "sess-retry", status: .transcribing))
    try await store.save(makeRecording(id: "rec-retry", sessionId: "sess-retry", status: .complete))

    let fetched = try await store.fetch(sessionId: "sess-retry")
    #expect(try await store.count() == 1)
    #expect(fetched?.id == "rec-first")
    #expect(fetched?.status == RecordingStatus.complete.rawValue)
}

// MARK: - fetchAll Returns Multiple Records

@Test func recordingStoreFetchAllReturnsMultipleRecords() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let recordings = [
        makeRecording(id: "r1", sessionId: "s1"),
        makeRecording(id: "r2", sessionId: "s2"),
        makeRecording(id: "r3", sessionId: "s3"),
    ]
    for r in recordings { try await store.save(r) }

    let all = try await store.fetchAll()
    #expect(all.count == 3)
}

@Test func recordingStoreFetchAllReturnsEmptyWhenStoreIsEmpty() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let all = try await store.fetchAll()
    #expect(all.isEmpty)
}

@Test func recordingStoreFetchAllOrderedByCreatedAtDescending() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    // Stagger createdAt with distinct ISO8601 timestamps
    let fmt = ISO8601DateFormatter()
    let base = Date()
    var r1 = makeRecording(id: "ord-1", sessionId: "so1")
    var r2 = makeRecording(id: "ord-2", sessionId: "so2")
    var r3 = makeRecording(id: "ord-3", sessionId: "so3")
    r1.createdAt = fmt.string(from: base.addingTimeInterval(-20))
    r2.createdAt = fmt.string(from: base.addingTimeInterval(-10))
    r3.createdAt = fmt.string(from: base)

    for r in [r1, r2, r3] { try await store.save(r) }

    let all = try await store.fetchAll()
    // Newest first
    #expect(all.first?.id == "ord-3")
    #expect(all.last?.id == "ord-1")
}

// MARK: - Delete by ID

@Test func recordingStoreDeleteById() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let recording = makeRecording(id: "del-1", sessionId: "sess-del")
    try await store.save(recording)

    let countBefore = try await store.count()
    #expect(countBefore == 1)

    try await store.delete(id: "del-1")

    let countAfter = try await store.count()
    #expect(countAfter == 0)

    let fetched = try await store.fetch(sessionId: "sess-del")
    #expect(fetched == nil)
}

@Test func recordingStoreDeleteNonExistentIdDoesNotThrow() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    // Deleting a non-existent ID should succeed silently
    try await store.delete(id: "this-does-not-exist")
    let count = try await store.count()
    #expect(count == 0)
}

@Test func recordingStoreDeleteAllClearsStore() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    for i in 1...5 {
        try await store.save(makeRecording(id: "da-\(i)", sessionId: "ds-\(i)"))
    }
    #expect(try await store.count() == 5)

    try await store.deleteAll()
    #expect(try await store.count() == 0)
}

// MARK: - Search by Label

@Test func recordingStoreSearchMatchesByLabel() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let withLabel = makeRecording(id: "lbl-1", sessionId: "slbl-1", labels: "technical, senior, STAR")
    let noMatch = makeRecording(id: "lbl-2", sessionId: "slbl-2", labels: "behavioral, communication")
    try await store.save(withLabel)
    try await store.save(noMatch)

    let results = try await store.search(query: "technical")
    #expect(results.count == 1)
    #expect(results.first?.id == "lbl-1")
}

@Test func recordingStoreSearchIsCaseInsensitiveForLabels() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let recording = makeRecording(id: "case-1", sessionId: "scase-1", labels: "Technical, Senior")
    try await store.save(recording)

    // SQLite LIKE is case-insensitive for ASCII by default
    let results = try await store.search(query: "technical")
    #expect(results.count == 1)
}

@Test func recordingStoreSearchReturnsNothingForNoMatch() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let recording = makeRecording(id: "nm-1", sessionId: "snm-1", labels: "behavioral")
    try await store.save(recording)

    let results = try await store.search(query: "quantum-physics")
    #expect(results.isEmpty)
}

// MARK: - Search by Transcript Text

@Test func recordingStoreSearchMatchesByTranscriptText() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    // Transcript with a distinctive phrase
    let transcript = """
    [{"id":"t1","startTime":0,"endTime":2,"text":"Tell me about async await","speaker":"ai","confidence":0.9}]
    """
    let withText = makeRecording(id: "trx-1", sessionId: "strx-1", transcriptJSON: transcript)
    let noText = makeRecording(id: "trx-2", sessionId: "strx-2", transcriptJSON: "[]")

    try await store.save(withText)
    try await store.save(noText)

    let results = try await store.search(query: "async await")
    #expect(results.count == 1)
    #expect(results.first?.id == "trx-1")
}

@Test func recordingStoreSearchMatchesBothLabelAndTranscript() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let labelMatch = makeRecording(id: "both-1", sessionId: "sboth-1", labels: "swift")
    let transcriptMatch = makeRecording(
        id: "both-2",
        sessionId: "sboth-2",
        transcriptJSON: "[{\"id\":\"x\",\"startTime\":0,\"endTime\":1,\"text\":\"swift concurrency\",\"speaker\":\"user\",\"confidence\":0.8}]"
    )
    let noMatch = makeRecording(id: "both-3", sessionId: "sboth-3")

    try await store.save(labelMatch)
    try await store.save(transcriptMatch)
    try await store.save(noMatch)

    let results = try await store.search(query: "swift")
    #expect(results.count == 2)
}

// MARK: - totalRecordingSize

@Test func recordingStoreTotalSizeCalculation() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let r1 = makeRecording(id: "sz-1", sessionId: "ssz-1", fileSize: 1_000_000)
    let r2 = makeRecording(id: "sz-2", sessionId: "ssz-2", fileSize: 2_500_000)
    let r3 = makeRecording(id: "sz-3", sessionId: "ssz-3", fileSize: 500_000)

    try await store.save(r1)
    try await store.save(r2)
    try await store.save(r3)

    let total = try await store.totalRecordingSize()
    #expect(total == 4_000_000)
}

@Test func recordingStoreTotalSizeIsZeroWhenEmpty() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let total = try await store.totalRecordingSize()
    #expect(total == 0)
}

@Test func recordingStoreTotalSizeUpdatesAfterDeletion() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let r1 = makeRecording(id: "szd-1", sessionId: "sszd-1", fileSize: 3_000_000)
    let r2 = makeRecording(id: "szd-2", sessionId: "sszd-2", fileSize: 1_000_000)
    try await store.save(r1)
    try await store.save(r2)

    let totalBefore = try await store.totalRecordingSize()
    #expect(totalBefore == 4_000_000)

    try await store.delete(id: "szd-1")

    let totalAfter = try await store.totalRecordingSize()
    #expect(totalAfter == 1_000_000)
}

// MARK: - count

@Test func recordingStoreCountReturnsZeroForEmptyStore() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)
    #expect(try await store.count() == 0)
}

@Test func recordingStoreCountIncrementsOnSave() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    try await store.save(makeRecording(id: "cnt-1", sessionId: "scnt-1"))
    #expect(try await store.count() == 1)

    try await store.save(makeRecording(id: "cnt-2", sessionId: "scnt-2"))
    #expect(try await store.count() == 2)
}

// MARK: - fetchById

@Test func recordingStoreFetchByIdReturnsCorrectRecord() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let recording = makeRecording(id: "fid-1", sessionId: "sfid-1", duration: 450)
    try await store.save(recording)

    let fetched = try await store.fetchById(id: "fid-1")
    #expect(fetched != nil)
    #expect(fetched?.duration == 450)
}

@Test func recordingStoreFetchByIdReturnsNilForMissingRecord() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let fetched = try await store.fetchById(id: "definitely-not-there")
    #expect(fetched == nil)
}

// MARK: - Status Persistence

@Test func recordingStorePersistsAllStatusValues() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)

    let statuses: [RecordingStatus] = [.recording, .transcribing, .analyzing, .complete, .failed]

    for (index, status) in statuses.enumerated() {
        let recording = makeRecording(id: "st-\(index)", sessionId: "sst-\(index)", status: status)
        try await store.save(recording)

        let fetched = try await store.fetchById(id: "st-\(index)")
        #expect(fetched?.recordingStatus == status)
    }
}

// MARK: - File lifecycle

@Test func recordingStoreDeleteWithFileRemovesRowAndAudioFile() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)
    let relativePath = "tests/\(UUID().uuidString).m4a"
    let url = try #require(RecordingPath.url(for: relativePath))
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("audio".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    try await store.save(makeRecording(id: "file-delete", sessionId: "file-delete-session", audioPath: relativePath))
    try await store.deleteWithFile(id: "file-delete")

    #expect(try await store.fetchById(id: "file-delete") == nil)
    #expect(!FileManager.default.fileExists(atPath: url.path))
}

@Test func recordingStoreDeleteWithFileKeepsAudioReferencedByAnotherRow() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = RecordingStore(database: db)
    let relativePath = "tests/\(UUID().uuidString).m4a"
    let url = try #require(RecordingPath.url(for: relativePath))
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("audio".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    try await store.save(makeRecording(id: "shared-1", sessionId: "shared-session-1", audioPath: relativePath))
    try await store.save(makeRecording(id: "shared-2", sessionId: "shared-session-2", audioPath: relativePath))

    try await store.deleteWithFile(id: "shared-1")
    #expect(FileManager.default.fileExists(atPath: url.path))

    try await store.deleteWithFile(id: "shared-2")
    #expect(!FileManager.default.fileExists(atPath: url.path))
}
