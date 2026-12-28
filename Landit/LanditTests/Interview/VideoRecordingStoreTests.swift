import Foundation
import Testing
@testable import Landit

@Test func videoRecordingStoreDeleteWithFileRemovesRowAndBothFiles() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = VideoRecordingStore(database: db)
    let id = UUID().uuidString
    let filePath = "video/tests-\(id).mov"
    let thumbnailPath = "video/thumbs/tests-\(id).jpg"
    let videoURL = try #require(RecordingPath.url(for: filePath))
    let thumbnailURL = try #require(RecordingPath.url(for: thumbnailPath))
    try FileManager.default.createDirectory(at: videoURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: thumbnailURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("video".utf8).write(to: videoURL)
    try Data("thumbnail".utf8).write(to: thumbnailURL)
    defer {
        try? FileManager.default.removeItem(at: videoURL)
        try? FileManager.default.removeItem(at: thumbnailURL)
    }

    let recording = VideoRecording(
        id: id,
        title: "Lifecycle test",
        filePath: filePath,
        thumbnailPath: thumbnailPath,
        status: .saved
    )
    try await store.save(recording)
    try await store.deleteWithFile(id: id)

    #expect(try await store.fetchById(id: id) == nil)
    #expect(!FileManager.default.fileExists(atPath: videoURL.path))
    #expect(!FileManager.default.fileExists(atPath: thumbnailURL.path))
}

@Test func videoRecordingStoreDeleteWithFileDoesNotRemoveSharedVideo() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = VideoRecordingStore(database: db)
    let id = UUID().uuidString
    let filePath = "video/tests-shared-\(id).mov"
    let thumbnailPath = "video/thumbs/tests-shared-\(id).jpg"
    let videoURL = try #require(RecordingPath.url(for: filePath))
    let thumbnailURL = try #require(RecordingPath.url(for: thumbnailPath))
    try FileManager.default.createDirectory(at: videoURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: thumbnailURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("video".utf8).write(to: videoURL)
    try Data("thumbnail".utf8).write(to: thumbnailURL)
    defer {
        try? FileManager.default.removeItem(at: videoURL)
        try? FileManager.default.removeItem(at: thumbnailURL)
    }

    let first = VideoRecording(id: "video-shared-1", filePath: filePath, thumbnailPath: thumbnailPath, status: .saved)
    let second = VideoRecording(id: "video-shared-2", filePath: filePath, thumbnailPath: thumbnailPath, status: .saved)
    try await store.save(first)
    try await store.save(second)

    try await store.deleteWithFile(id: first.id)
    #expect(FileManager.default.fileExists(atPath: videoURL.path))
    #expect(FileManager.default.fileExists(atPath: thumbnailURL.path))

    try await store.deleteWithFile(id: second.id)
    #expect(!FileManager.default.fileExists(atPath: videoURL.path))
    #expect(!FileManager.default.fileExists(atPath: thumbnailURL.path))
}
