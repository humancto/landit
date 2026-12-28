import Foundation
import GRDB

/// Resolves persisted recording paths without allowing them to escape the
/// app's recordings directory. These values can be restored from an import or
/// an older database, so they are treated as untrusted even though new paths
/// are generated internally.
enum RecordingPath {
    private static var recordingsRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landit/recordings", isDirectory: true)
            .standardizedFileURL
    }

    static func url(for relativePath: String) -> URL? {
        guard !relativePath.isEmpty,
              !relativePath.hasPrefix("/"),
              !relativePath.contains("\0") else { return nil }

        let root = recordingsRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = root.appendingPathComponent(relativePath).resolvingSymlinksInPath().standardizedFileURL
        let rootPath = root.path
        guard candidate.path == rootPath || candidate.path.hasPrefix(rootPath + "/") else {
            return nil
        }
        return candidate
    }
}

// MARK: - TranscriptSegment

/// A single segment of speech in a recorded interview transcript.
struct TranscriptSegment: Codable, Identifiable, Sendable {
    var id: String
    var startTime: TimeInterval
    var endTime: TimeInterval
    var text: String
    var speaker: Speaker
    var confidence: Float

    enum Speaker: String, Codable, Sendable {
        case user
        case ai
    }

    init(
        id: String = UUID().uuidString,
        startTime: TimeInterval,
        endTime: TimeInterval,
        text: String,
        speaker: Speaker,
        confidence: Float
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
        self.speaker = speaker
        self.confidence = confidence
    }

    /// Formatted timestamp like "[0:05]" or "[12:30]".
    var formattedTimestamp: String {
        let mins = Int(startTime) / 60
        let secs = Int(startTime) % 60
        return String(format: "[%d:%02d]", mins, secs)
    }
}

// MARK: - KeyMoment

/// A notable moment during an interview (e.g., strong answer, hesitation).
struct KeyMoment: Codable, Identifiable, Sendable {
    var id: String
    var timestamp: TimeInterval
    var label: String
    var assessment: String

    init(
        id: String = UUID().uuidString,
        timestamp: TimeInterval,
        label: String,
        assessment: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.label = label
        self.assessment = assessment
    }
}

// MARK: - AnswerScore

/// Per-question scoring result.
struct AnswerScore: Codable, Identifiable, Sendable {
    var id: String
    var question: String
    var score: Int          // 0-100
    var category: String    // e.g. "Communication", "Technical Depth"
    var feedback: String

    init(
        id: String = UUID().uuidString,
        question: String,
        score: Int,
        category: String,
        feedback: String
    ) {
        self.id = id
        self.question = question
        self.score = score
        self.category = category
        self.feedback = feedback
    }
}

// MARK: - SessionAnalysis

/// Full AI-generated analysis of a recorded interview session.
struct SessionAnalysis: Codable, Sendable {
    var summary: String
    var strengths: [String]
    var improvements: [String]
    var keyMoments: [KeyMoment]
    var answerScores: [AnswerScore]
    var overallScore: Int       // 0-100
    var labels: [String]        // searchable tags

    static let empty = SessionAnalysis(
        summary: "",
        strengths: [],
        improvements: [],
        keyMoments: [],
        answerScores: [],
        overallScore: 0,
        labels: []
    )
}

// MARK: - RecordingStatus

enum RecordingStatus: String, Codable, Sendable {
    case recording
    case transcribing
    case analyzing
    case complete
    case failed
}

// MARK: - AudioQuality

enum AudioQuality: String, CaseIterable, Sendable {
    case standard = "standard"
    case high = "high"

    var displayName: String {
        switch self {
        case .standard: return "Standard (smaller files)"
        case .high: return "High (better transcription)"
        }
    }

    var sampleRate: Double {
        switch self {
        case .standard: return 44100
        case .high: return 48000
        }
    }

    var bitRate: Int {
        switch self {
        case .standard: return 96000
        case .high: return 192000
        }
    }
}

// MARK: - VideoQuality

enum VideoQuality: String, CaseIterable, Sendable {
    case hd720 = "720p"
    case hd1080 = "1080p"

    var displayName: String {
        switch self {
        case .hd720: return "720p (smaller files)"
        case .hd1080: return "1080p (higher quality)"
        }
    }

    var width: Int {
        switch self {
        case .hd720: return 1280
        case .hd1080: return 1920
        }
    }

    var height: Int {
        switch self {
        case .hd720: return 720
        case .hd1080: return 1080
        }
    }

    var bitRate: Int {
        switch self {
        case .hd720: return 2_500_000
        case .hd1080: return 4_000_000
        }
    }
}

// MARK: - SessionRecording (GRDB Model)

/// Persisted record of a session's audio recording and derived analysis.
struct SessionRecording: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    var id: String
    var sessionId: String
    var audioPath: String       // relative path within recordings dir
    var duration: Double        // seconds
    var fileSize: Int64         // bytes
    var transcriptJSON: String  // JSON array of TranscriptSegment
    var analysisJSON: String    // JSON of SessionAnalysis
    var labels: String          // comma-separated searchable labels
    var status: String          // RecordingStatus.rawValue
    var createdAt: String
    var updatedAt: String

    static let databaseTableName = "sessionRecordings"

    init(
        id: String = UUID().uuidString,
        sessionId: String,
        audioPath: String = "",
        duration: Double = 0,
        fileSize: Int64 = 0,
        transcriptJSON: String = "[]",
        analysisJSON: String = "{}",
        labels: String = "",
        status: RecordingStatus = .recording,
        createdAt: String = CachedFormatters.iso8601.string(from: Date()),
        updatedAt: String = CachedFormatters.iso8601.string(from: Date())
    ) {
        self.id = id
        self.sessionId = sessionId
        self.audioPath = audioPath
        self.duration = duration
        self.fileSize = fileSize
        self.transcriptJSON = transcriptJSON
        self.analysisJSON = analysisJSON
        self.labels = labels
        self.status = status.rawValue
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // MARK: - Decoded accessors

    var recordingStatus: RecordingStatus {
        RecordingStatus(rawValue: status) ?? .failed
    }

    var decodedTranscript: [TranscriptSegment] {
        guard let data = transcriptJSON.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([TranscriptSegment].self, from: data)) ?? []
    }

    var decodedAnalysis: SessionAnalysis? {
        guard !analysisJSON.isEmpty, analysisJSON != "{}",
              let data = analysisJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(SessionAnalysis.self, from: data)
    }

    var labelList: [String] {
        labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var formattedDuration: String {
        let total = Int(duration)
        let mins = total / 60
        let secs = total % 60
        return secs > 0 ? "\(mins)m \(secs)s" : "\(mins)m"
    }

    var formattedFileSize: String {
        let mb = Double(fileSize) / 1_048_576
        if mb < 1 {
            return String(format: "%.0f KB", mb * 1024)
        }
        return String(format: "%.1f MB", mb)
    }

    /// Absolute URL for the audio file.
    var audioURL: URL? {
        RecordingPath.url(for: audioPath)
    }
}
