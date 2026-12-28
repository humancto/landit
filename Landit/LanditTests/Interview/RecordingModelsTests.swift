import Foundation
import Testing
@testable import Landit

// MARK: - SessionRecording: Default Values

@Test func sessionRecordingDefaultValues() {
    let recording = SessionRecording(sessionId: "session-abc")
    #expect(!recording.id.isEmpty)
    #expect(recording.sessionId == "session-abc")
    #expect(recording.audioPath == "")
    #expect(recording.duration == 0)
    #expect(recording.fileSize == 0)
    #expect(recording.transcriptJSON == "[]")
    #expect(recording.analysisJSON == "{}")
    #expect(recording.labels == "")
    #expect(recording.status == RecordingStatus.recording.rawValue)
    #expect(!recording.createdAt.isEmpty)
    #expect(!recording.updatedAt.isEmpty)
}

@Test func sessionRecordingGeneratesUniqueIds() {
    let r1 = SessionRecording(sessionId: "s1")
    let r2 = SessionRecording(sessionId: "s2")
    #expect(r1.id != r2.id)
}

// MARK: - TranscriptSegment: JSON Round-Trip

@Test func transcriptSegmentEncodeDecodeRoundTrip() throws {
    let segment = TranscriptSegment(
        id: "seg-1",
        startTime: 1.5,
        endTime: 4.2,
        text: "Tell me about yourself.",
        speaker: .ai,
        confidence: 0.93
    )

    let data = try JSONEncoder().encode(segment)
    let decoded = try JSONDecoder().decode(TranscriptSegment.self, from: data)

    #expect(decoded.id == "seg-1")
    #expect(decoded.startTime == 1.5)
    #expect(decoded.endTime == 4.2)
    #expect(decoded.text == "Tell me about yourself.")
    #expect(decoded.speaker == .ai)
    #expect(decoded.confidence == 0.93)
}

@Test func transcriptSegmentUserSpeakerRoundTrip() throws {
    let segment = TranscriptSegment(
        id: "seg-2",
        startTime: 5.0,
        endTime: 12.0,
        text: "I have 5 years of Swift experience.",
        speaker: .user,
        confidence: 0.88
    )

    let data = try JSONEncoder().encode(segment)
    let decoded = try JSONDecoder().decode(TranscriptSegment.self, from: data)
    #expect(decoded.speaker == .user)
}

@Test func transcriptSegmentArrayEncodeDecodeRoundTrip() throws {
    let segments = [
        TranscriptSegment(id: "a", startTime: 0, endTime: 2, text: "Hello", speaker: .ai, confidence: 0.9),
        TranscriptSegment(id: "b", startTime: 3, endTime: 7, text: "I'm Archy", speaker: .user, confidence: 0.85),
    ]

    let data = try JSONEncoder().encode(segments)
    let decoded = try JSONDecoder().decode([TranscriptSegment].self, from: data)

    #expect(decoded.count == 2)
    #expect(decoded[0].id == "a")
    #expect(decoded[1].text == "I'm Archy")
}

// MARK: - SessionAnalysis: JSON Round-Trip

@Test func sessionAnalysisEncodeDecodeRoundTrip() throws {
    let moment = KeyMoment(id: "km-1", timestamp: 10.5, label: "Strong Answer", assessment: "Candidate demonstrated depth.")
    let score = AnswerScore(id: "as-1", question: "Describe a challenge", score: 82, category: "Communication", feedback: "Clear and concise.")
    let analysis = SessionAnalysis(
        summary: "Overall strong session",
        strengths: ["Communication", "Problem Solving"],
        improvements: ["More examples"],
        keyMoments: [moment],
        answerScores: [score],
        overallScore: 80,
        labels: ["technical", "senior"]
    )

    let data = try JSONEncoder().encode(analysis)
    let decoded = try JSONDecoder().decode(SessionAnalysis.self, from: data)

    #expect(decoded.summary == "Overall strong session")
    #expect(decoded.strengths == ["Communication", "Problem Solving"])
    #expect(decoded.improvements == ["More examples"])
    #expect(decoded.overallScore == 80)
    #expect(decoded.labels == ["technical", "senior"])
    #expect(decoded.keyMoments.count == 1)
    #expect(decoded.keyMoments[0].label == "Strong Answer")
    #expect(decoded.keyMoments[0].timestamp == 10.5)
    #expect(decoded.answerScores.count == 1)
    #expect(decoded.answerScores[0].score == 82)
    #expect(decoded.answerScores[0].category == "Communication")
}

@Test func sessionAnalysisEmptyStaticValue() {
    let empty = SessionAnalysis.empty
    #expect(empty.summary == "")
    #expect(empty.strengths.isEmpty)
    #expect(empty.improvements.isEmpty)
    #expect(empty.keyMoments.isEmpty)
    #expect(empty.answerScores.isEmpty)
    #expect(empty.overallScore == 0)
    #expect(empty.labels.isEmpty)
}

@Test func keyMomentEncodeDecodeRoundTrip() throws {
    let moment = KeyMoment(id: "km-2", timestamp: 42.0, label: "Hesitation", assessment: "Candidate paused before answering.")

    let data = try JSONEncoder().encode(moment)
    let decoded = try JSONDecoder().decode(KeyMoment.self, from: data)

    #expect(decoded.id == "km-2")
    #expect(decoded.timestamp == 42.0)
    #expect(decoded.label == "Hesitation")
    #expect(decoded.assessment == "Candidate paused before answering.")
}

@Test func answerScoreEncodeDecodeRoundTrip() throws {
    let score = AnswerScore(
        id: "as-2",
        question: "What is a retain cycle?",
        score: 95,
        category: "Technical Depth",
        feedback: "Excellent explanation with example."
    )

    let data = try JSONEncoder().encode(score)
    let decoded = try JSONDecoder().decode(AnswerScore.self, from: data)

    #expect(decoded.id == "as-2")
    #expect(decoded.score == 95)
    #expect(decoded.category == "Technical Depth")
    #expect(decoded.feedback == "Excellent explanation with example.")
}

// MARK: - labelList Parsing

@Test func labelListParsesCommaSeparatedLabels() {
    var recording = SessionRecording(sessionId: "s")
    recording.labels = "technical, senior, STAR method"
    #expect(recording.labelList == ["technical", "senior", "STAR method"])
}

@Test func labelListHandlesEmptyString() {
    var recording = SessionRecording(sessionId: "s")
    recording.labels = ""
    #expect(recording.labelList.isEmpty)
}

@Test func labelListHandlesSingleLabel() {
    var recording = SessionRecording(sessionId: "s")
    recording.labels = "behavioral"
    #expect(recording.labelList == ["behavioral"])
}

@Test func labelListTrimsWhitespaceAroundCommas() {
    var recording = SessionRecording(sessionId: "s")
    recording.labels = "  clarity ,  confidence  ,  depth  "
    #expect(recording.labelList == ["clarity", "confidence", "depth"])
}

@Test func labelListFiltersEmptySegments() {
    var recording = SessionRecording(sessionId: "s")
    recording.labels = "a,,b,,"
    // Empty segments after split should be removed
    let list = recording.labelList
    #expect(!list.contains(""))
    #expect(list.contains("a"))
    #expect(list.contains("b"))
}

// MARK: - formattedDuration

@Test func formattedDurationZeroSeconds() {
    var recording = SessionRecording(sessionId: "s")
    recording.duration = 0
    // 0 total seconds: 0 mins, 0 secs — secs is 0 so no "0s" appended
    #expect(recording.formattedDuration == "0m")
}

@Test func formattedDurationThirtySeconds() {
    var recording = SessionRecording(sessionId: "s")
    recording.duration = 30
    #expect(recording.formattedDuration == "0m 30s")
}

@Test func formattedDurationSixtyFiveSeconds() {
    var recording = SessionRecording(sessionId: "s")
    recording.duration = 65
    #expect(recording.formattedDuration == "1m 5s")
}

@Test func formattedDurationExactMinute() {
    var recording = SessionRecording(sessionId: "s")
    recording.duration = 60
    // 60 seconds = 1 min 0 secs — secs == 0 so no seconds suffix
    #expect(recording.formattedDuration == "1m")
}

@Test func formattedDuration3661Seconds() {
    var recording = SessionRecording(sessionId: "s")
    recording.duration = 3661
    // 3661 / 60 = 61 minutes, 3661 % 60 = 1 second
    #expect(recording.formattedDuration == "61m 1s")
}

// MARK: - formattedFileSize

@Test func formattedFileSizeBytes() {
    var recording = SessionRecording(sessionId: "s")
    recording.fileSize = 512   // 512 bytes → 0.5 KB → shown as KB since < 1 MB
    let result = recording.formattedFileSize
    #expect(result.contains("KB"))
}

@Test func formattedFileSizeKilobytes() {
    var recording = SessionRecording(sessionId: "s")
    recording.fileSize = 102_400  // 100 KB (100 * 1024)
    let result = recording.formattedFileSize
    #expect(result.contains("KB"))
    #expect(!result.contains("MB"))
}

@Test func formattedFileSizeMegabytes() {
    var recording = SessionRecording(sessionId: "s")
    recording.fileSize = 2_097_152  // exactly 2 MB (2 * 1024 * 1024)
    let result = recording.formattedFileSize
    #expect(result.contains("MB"))
    #expect(result.hasPrefix("2.0"))
}

@Test func formattedFileSizeLargeMB() {
    var recording = SessionRecording(sessionId: "s")
    recording.fileSize = 15_728_640  // 15 MB
    let result = recording.formattedFileSize
    #expect(result.contains("MB"))
    #expect(result.hasPrefix("15.0"))
}

// MARK: - audioURL Construction

@Test func audioURLIsNilWhenPathIsEmpty() {
    let recording = SessionRecording(sessionId: "s")
    // audioPath defaults to ""
    #expect(recording.audioURL == nil)
}

@Test func audioURLIsConstructedFromPath() {
    var recording = SessionRecording(sessionId: "s")
    recording.audioPath = "my-session.m4a"
    guard let url = recording.audioURL else {
        Issue.record("Expected non-nil audioURL for a non-empty audioPath")
        return
    }
    #expect(url.lastPathComponent == "my-session.m4a")
    #expect(url.path.contains("Landit/recordings"))
}

@Test func audioURLContainsApplicationSupportDirectory() {
    var recording = SessionRecording(sessionId: "s")
    recording.audioPath = "abc123.m4a"
    guard let url = recording.audioURL else {
        Issue.record("Expected non-nil audioURL")
        return
    }
    // Should be rooted under Application Support
    #expect(url.path.contains("Application Support"))
}

// MARK: - RecordingStatus Enum rawValues

@Test func recordingStatusRawValues() {
    #expect(RecordingStatus.recording.rawValue == "recording")
    #expect(RecordingStatus.transcribing.rawValue == "transcribing")
    #expect(RecordingStatus.analyzing.rawValue == "analyzing")
    #expect(RecordingStatus.complete.rawValue == "complete")
    #expect(RecordingStatus.failed.rawValue == "failed")
}

@Test func recordingStatusInitFromRawValue() {
    #expect(RecordingStatus(rawValue: "recording") == .recording)
    #expect(RecordingStatus(rawValue: "transcribing") == .transcribing)
    #expect(RecordingStatus(rawValue: "analyzing") == .analyzing)
    #expect(RecordingStatus(rawValue: "complete") == .complete)
    #expect(RecordingStatus(rawValue: "failed") == .failed)
    #expect(RecordingStatus(rawValue: "unknown") == nil)
}

@Test func recordingStatusAccessorFallsBackToFailed() {
    var recording = SessionRecording(sessionId: "s")
    recording.status = "not_a_real_status"
    #expect(recording.recordingStatus == .failed)
}

@Test func recordingStatusAccessorReturnsCorrectEnum() {
    var recording = SessionRecording(sessionId: "s")
    recording.status = RecordingStatus.complete.rawValue
    #expect(recording.recordingStatus == .complete)
}

// MARK: - AudioQuality Settings

@Test func audioQualityStandardSettings() {
    #expect(AudioQuality.standard.sampleRate == 44100)
    #expect(AudioQuality.standard.bitRate == 96000)
    #expect(AudioQuality.standard.rawValue == "standard")
}

@Test func audioQualityHighSettings() {
    #expect(AudioQuality.high.sampleRate == 48000)
    #expect(AudioQuality.high.bitRate == 192000)
    #expect(AudioQuality.high.rawValue == "high")
}

@Test func audioQualityDisplayNames() {
    #expect(AudioQuality.standard.displayName.contains("Standard"))
    #expect(AudioQuality.high.displayName.contains("High"))
}

@Test func audioQualityCaseIterableContainsBothCases() {
    let all = AudioQuality.allCases
    #expect(all.count == 2)
    #expect(all.contains(.standard))
    #expect(all.contains(.high))
}

// MARK: - decodedTranscript: Edge Cases

@Test func decodedTranscriptParsesValidJSON() throws {
    let segments = [
        TranscriptSegment(id: "t1", startTime: 0, endTime: 3, text: "Hello", speaker: .ai, confidence: 0.9)
    ]
    let json = String(data: try JSONEncoder().encode(segments), encoding: .utf8)!

    var recording = SessionRecording(sessionId: "s")
    recording.transcriptJSON = json

    let decoded = recording.decodedTranscript
    #expect(decoded.count == 1)
    #expect(decoded[0].text == "Hello")
}

@Test func decodedTranscriptReturnsEmptyArrayForEmptyJSON() {
    var recording = SessionRecording(sessionId: "s")
    recording.transcriptJSON = "[]"
    #expect(recording.decodedTranscript.isEmpty)
}

@Test func decodedTranscriptReturnsEmptyArrayForMalformedJSON() {
    var recording = SessionRecording(sessionId: "s")
    recording.transcriptJSON = "not valid json at all"
    #expect(recording.decodedTranscript.isEmpty)
}

@Test func decodedTranscriptReturnsEmptyArrayForNullString() {
    var recording = SessionRecording(sessionId: "s")
    recording.transcriptJSON = "null"
    #expect(recording.decodedTranscript.isEmpty)
}

// MARK: - decodedAnalysis: Edge Cases

@Test func decodedAnalysisParsesValidJSON() throws {
    let analysis = SessionAnalysis(
        summary: "Good session",
        strengths: ["Clear answers"],
        improvements: [],
        keyMoments: [],
        answerScores: [],
        overallScore: 75,
        labels: ["behavioral"]
    )
    let json = String(data: try JSONEncoder().encode(analysis), encoding: .utf8)!

    var recording = SessionRecording(sessionId: "s")
    recording.analysisJSON = json

    let decoded = recording.decodedAnalysis
    #expect(decoded != nil)
    #expect(decoded?.summary == "Good session")
    #expect(decoded?.overallScore == 75)
}

@Test func decodedAnalysisReturnsNilForEmptyBraces() {
    var recording = SessionRecording(sessionId: "s")
    recording.analysisJSON = "{}"
    #expect(recording.decodedAnalysis == nil)
}

@Test func decodedAnalysisReturnsNilForEmptyString() {
    var recording = SessionRecording(sessionId: "s")
    recording.analysisJSON = ""
    #expect(recording.decodedAnalysis == nil)
}

@Test func decodedAnalysisReturnsNilForMalformedJSON() {
    var recording = SessionRecording(sessionId: "s")
    recording.analysisJSON = "{ this is not valid }"
    #expect(recording.decodedAnalysis == nil)
}

@Test func recordingPathsRejectTraversal() {
    var audio = SessionRecording(sessionId: "s")
    audio.audioPath = "../../outside.m4a"
    #expect(audio.audioURL == nil)

    var video = VideoRecording()
    video.filePath = "../../outside.mov"
    video.thumbnailPath = "/tmp/outside.jpg"
    #expect(video.videoURL == nil)
    #expect(video.thumbnailURL == nil)
}

@Test func rawAndTranscriptionRecordingsUseDifferentPaths() async throws {
    let sessionId = UUID().uuidString
    let rawRecorder = SessionRecorder()
    let rawURL = try await rawRecorder.start(mode: .audioOnly, sessionId: sessionId)

    let transcriptionRecorder = AudioRecorder()
    let transcriptionURL = try transcriptionRecorder.startRecording(sessionId: sessionId)

    #expect(rawURL != transcriptionURL)
    #expect(rawURL.lastPathComponent == "\(sessionId).session.m4a")
    #expect(transcriptionURL.lastPathComponent == "\(sessionId).m4a")

    _ = await rawRecorder.stop()
    _ = transcriptionRecorder.stopRecording()
}
