import Foundation
import Testing
@testable import Landit

// MARK: - VideoRecording: Default Values

@Test func videoRecordingDefaultValues() {
    let recording = VideoRecording()
    #expect(!recording.id.isEmpty)
    #expect(recording.title == "")
    #expect(recording.mode == VideoRecordingMode.cameraOnly.rawValue)
    #expect(recording.filePath == "")
    #expect(recording.thumbnailPath == "")
    #expect(recording.duration == 0)
    #expect(recording.fileSize == 0)
    #expect(recording.transcriptJSON == "[]")
    #expect(recording.analysisJSON == "{}")
    #expect(recording.tags == "")
    #expect(recording.applicationId == nil)
    #expect(recording.status == VideoRecordingStatus.recording.rawValue)
    #expect(!recording.createdAt.isEmpty)
    #expect(!recording.updatedAt.isEmpty)
}

@Test func videoRecordingGeneratesUniqueIds() {
    let r1 = VideoRecording()
    let r2 = VideoRecording()
    #expect(r1.id != r2.id)
}

@Test func videoRecordingInitWithCustomValues() {
    let recording = VideoRecording(
        title: "My Practice Run",
        mode: .screenCamera,
        filePath: "video/abc.mov",
        thumbnailPath: "video/thumbs/abc.jpg",
        duration: 120.5,
        fileSize: 5_242_880,
        tags: "interview, practice",
        applicationId: "app-123",
        status: .saved
    )
    #expect(recording.title == "My Practice Run")
    #expect(recording.mode == "screenCamera")
    #expect(recording.filePath == "video/abc.mov")
    #expect(recording.thumbnailPath == "video/thumbs/abc.jpg")
    #expect(recording.duration == 120.5)
    #expect(recording.fileSize == 5_242_880)
    #expect(recording.tags == "interview, practice")
    #expect(recording.applicationId == "app-123")
    #expect(recording.status == "saved")
}

// MARK: - VideoRecordingMode

@Test func videoRecordingModeRawValues() {
    #expect(VideoRecordingMode.cameraOnly.rawValue == "cameraOnly")
    #expect(VideoRecordingMode.screenOnly.rawValue == "screenOnly")
    #expect(VideoRecordingMode.screenCamera.rawValue == "screenCamera")
}

@Test func videoRecordingModeDisplayNames() {
    #expect(VideoRecordingMode.cameraOnly.displayName == "Camera")
    #expect(VideoRecordingMode.screenOnly.displayName == "Screen")
    #expect(VideoRecordingMode.screenCamera.displayName == "Screen + Camera")
}

@Test func videoRecordingModeIcons() {
    #expect(!VideoRecordingMode.cameraOnly.icon.isEmpty)
    #expect(!VideoRecordingMode.screenOnly.icon.isEmpty)
    #expect(!VideoRecordingMode.screenCamera.icon.isEmpty)
}

@Test func videoRecordingModeCaseIterable() {
    let all = VideoRecordingMode.allCases
    #expect(all.count == 3)
    #expect(all.contains(.cameraOnly))
    #expect(all.contains(.screenOnly))
    #expect(all.contains(.screenCamera))
}

// MARK: - VideoRecordingStatus

@Test func videoRecordingStatusRawValues() {
    #expect(VideoRecordingStatus.recording.rawValue == "recording")
    #expect(VideoRecordingStatus.saved.rawValue == "saved")
    #expect(VideoRecordingStatus.transcribing.rawValue == "transcribing")
    #expect(VideoRecordingStatus.transcribed.rawValue == "transcribed")
    #expect(VideoRecordingStatus.analyzing.rawValue == "analyzing")
    #expect(VideoRecordingStatus.analyzed.rawValue == "analyzed")
    #expect(VideoRecordingStatus.failed.rawValue == "failed")
}

@Test func videoRecordingStatusInitFromRawValue() {
    #expect(VideoRecordingStatus(rawValue: "recording") == .recording)
    #expect(VideoRecordingStatus(rawValue: "saved") == .saved)
    #expect(VideoRecordingStatus(rawValue: "transcribing") == .transcribing)
    #expect(VideoRecordingStatus(rawValue: "transcribed") == .transcribed)
    #expect(VideoRecordingStatus(rawValue: "analyzing") == .analyzing)
    #expect(VideoRecordingStatus(rawValue: "analyzed") == .analyzed)
    #expect(VideoRecordingStatus(rawValue: "failed") == .failed)
    #expect(VideoRecordingStatus(rawValue: "bogus") == nil)
}

// MARK: - Decoded Accessors

@Test func videoRecordingModeAccessor() {
    var recording = VideoRecording()
    recording.mode = "screenOnly"
    #expect(recording.recordingMode == .screenOnly)
}

@Test func videoRecordingModeAccessorFallsBackToCameraOnly() {
    var recording = VideoRecording()
    recording.mode = "invalid_mode"
    #expect(recording.recordingMode == .cameraOnly)
}

@Test func videoRecordingStatusAccessor() {
    var recording = VideoRecording()
    recording.status = "analyzed"
    #expect(recording.recordingStatus == .analyzed)
}

@Test func videoRecordingStatusAccessorFallsBackToFailed() {
    var recording = VideoRecording()
    recording.status = "unknown_status"
    #expect(recording.recordingStatus == .failed)
}

// MARK: - decodedTranscript

@Test func videoDecodedTranscriptParsesValidJSON() throws {
    let segments = [
        TranscriptSegment(id: "t1", startTime: 0, endTime: 3, text: "Hello", speaker: .user, confidence: 0.9)
    ]
    let json = String(data: try JSONEncoder().encode(segments), encoding: .utf8)!

    var recording = VideoRecording()
    recording.transcriptJSON = json

    let decoded = recording.decodedTranscript
    #expect(decoded.count == 1)
    #expect(decoded[0].text == "Hello")
    #expect(decoded[0].speaker == .user)
}

@Test func videoDecodedTranscriptReturnsEmptyForDefault() {
    let recording = VideoRecording()
    #expect(recording.decodedTranscript.isEmpty)
}

@Test func videoDecodedTranscriptReturnsEmptyForMalformed() {
    var recording = VideoRecording()
    recording.transcriptJSON = "not json"
    #expect(recording.decodedTranscript.isEmpty)
}

// MARK: - decodedAnalysis

@Test func videoDecodedAnalysisReturnsNilForEmptyBraces() {
    let recording = VideoRecording()
    #expect(recording.decodedAnalysis == nil)
}

@Test func videoDecodedAnalysisReturnsNilForEmptyString() {
    var recording = VideoRecording()
    recording.analysisJSON = ""
    #expect(recording.decodedAnalysis == nil)
}

@Test func videoDecodedAnalysisParsesValidJSON() throws {
    let analysis = VideoAnalysis(
        fillerWordCount: 12,
        fillerWords: ["um": 5, "uh": 4, "like": 3],
        wordsPerMinute: 145.0,
        pacingAssessment: "Good",
        contentFeedback: "Well structured presentation",
        confidenceRating: 78,
        improvements: ["Reduce filler words", "Slow down slightly"]
    )
    let json = String(data: try JSONEncoder().encode(analysis), encoding: .utf8)!

    var recording = VideoRecording()
    recording.analysisJSON = json

    let decoded = recording.decodedAnalysis
    #expect(decoded != nil)
    #expect(decoded?.fillerWordCount == 12)
    #expect(decoded?.wordsPerMinute == 145.0)
    #expect(decoded?.confidenceRating == 78)
    #expect(decoded?.improvements.count == 2)
}

@Test func videoDecodedAnalysisReturnsNilForMalformedJSON() {
    var recording = VideoRecording()
    recording.analysisJSON = "{ broken json }"
    #expect(recording.decodedAnalysis == nil)
}

// MARK: - VideoAnalysis

@Test func videoAnalysisEmptyStaticValue() {
    let empty = VideoAnalysis.empty
    #expect(empty.fillerWordCount == 0)
    #expect(empty.fillerWords.isEmpty)
    #expect(empty.wordsPerMinute == 0)
    #expect(empty.pacingAssessment == "")
    #expect(empty.contentFeedback == "")
    #expect(empty.confidenceRating == 0)
    #expect(empty.improvements.isEmpty)
}

@Test func videoAnalysisEncodeDecodeRoundTrip() throws {
    let analysis = VideoAnalysis(
        fillerWordCount: 8,
        fillerWords: ["um": 3, "like": 5],
        wordsPerMinute: 130,
        pacingAssessment: "Slightly fast",
        contentFeedback: "Good content structure",
        confidenceRating: 85,
        improvements: ["Slow down"]
    )

    let data = try JSONEncoder().encode(analysis)
    let decoded = try JSONDecoder().decode(VideoAnalysis.self, from: data)

    #expect(decoded.fillerWordCount == 8)
    #expect(decoded.fillerWords["um"] == 3)
    #expect(decoded.fillerWords["like"] == 5)
    #expect(decoded.wordsPerMinute == 130)
    #expect(decoded.confidenceRating == 85)
}

// MARK: - tagList

@Test func videoTagListParsesCommaSeparated() {
    var recording = VideoRecording()
    recording.tags = "interview, practice, stripe"
    #expect(recording.tagList == ["interview", "practice", "stripe"])
}

@Test func videoTagListHandlesEmptyString() {
    let recording = VideoRecording()
    #expect(recording.tagList.isEmpty)
}

@Test func videoTagListHandlesSingleTag() {
    var recording = VideoRecording()
    recording.tags = "presentation"
    #expect(recording.tagList == ["presentation"])
}

@Test func videoTagListTrimsWhitespace() {
    var recording = VideoRecording()
    recording.tags = "  a ,  b  ,  c  "
    #expect(recording.tagList == ["a", "b", "c"])
}

@Test func videoTagListFiltersEmptySegments() {
    var recording = VideoRecording()
    recording.tags = "a,,b,,"
    let list = recording.tagList
    #expect(!list.contains(""))
    #expect(list.contains("a"))
    #expect(list.contains("b"))
}

// MARK: - formattedDuration

@Test func videoFormattedDurationZero() {
    let recording = VideoRecording()
    #expect(recording.formattedDuration == "0s")
}

@Test func videoFormattedDurationSeconds() {
    var recording = VideoRecording()
    recording.duration = 45
    #expect(recording.formattedDuration == "45s")
}

@Test func videoFormattedDurationMinutesAndSeconds() {
    var recording = VideoRecording()
    recording.duration = 95
    #expect(recording.formattedDuration == "1m 35s")
}

@Test func videoFormattedDurationExactMinute() {
    var recording = VideoRecording()
    recording.duration = 120
    #expect(recording.formattedDuration == "2m")
}

// MARK: - formattedFileSize

@Test func videoFormattedFileSizeKB() {
    var recording = VideoRecording()
    recording.fileSize = 512_000
    let result = recording.formattedFileSize
    #expect(result.contains("KB"))
}

@Test func videoFormattedFileSizeMB() {
    var recording = VideoRecording()
    recording.fileSize = 10_485_760  // 10 MB
    let result = recording.formattedFileSize
    #expect(result.contains("MB"))
    #expect(result.hasPrefix("10.0"))
}

// MARK: - URL Accessors

@Test func videoURLIsNilWhenPathIsEmpty() {
    let recording = VideoRecording()
    #expect(recording.videoURL == nil)
}

@Test func videoURLIsConstructedFromPath() {
    var recording = VideoRecording()
    recording.filePath = "video/test.mov"
    guard let url = recording.videoURL else {
        Issue.record("Expected non-nil videoURL")
        return
    }
    #expect(url.lastPathComponent == "test.mov")
    #expect(url.path.contains("Landit/recordings/video"))
}

@Test func thumbnailURLIsNilWhenPathIsEmpty() {
    let recording = VideoRecording()
    #expect(recording.thumbnailURL == nil)
}

@Test func thumbnailURLIsConstructedFromPath() {
    var recording = VideoRecording()
    recording.thumbnailPath = "video/thumbs/test.jpg"
    guard let url = recording.thumbnailURL else {
        Issue.record("Expected non-nil thumbnailURL")
        return
    }
    #expect(url.lastPathComponent == "test.jpg")
    #expect(url.path.contains("Landit/recordings/video/thumbs"))
}
