import Foundation
import GRDB

// MARK: - VideoRecordingMode

enum VideoRecordingMode: String, Codable, Sendable, CaseIterable {
    case cameraOnly
    case screenOnly
    case screenCamera

    /// Screen + camera compositing is not yet implemented by the capture
    /// pipeline. Keep the enum value for backward-compatible database rows,
    /// but do not expose a mode that silently records only the screen.
    var isSupported: Bool { self != .screenCamera }

    var displayName: String {
        switch self {
        case .cameraOnly: return "Camera"
        case .screenOnly: return "Screen"
        case .screenCamera: return "Screen + Camera"
        }
    }

    var icon: String {
        switch self {
        case .cameraOnly: return "video.fill"
        case .screenOnly: return "rectangle.dashed.badge.record"
        case .screenCamera: return "rectangle.inset.filled.and.person.filled"
        }
    }
}

// MARK: - VideoRecordingStatus

enum VideoRecordingStatus: String, Codable, Sendable {
    case recording
    case saved
    case transcribing
    case transcribed
    case analyzing
    case analyzed
    case failed

    var displayName: String {
        switch self {
        case .recording: return "Recording"
        case .saved: return "Saved"
        case .transcribing: return "Transcribing"
        case .transcribed: return "Transcribed"
        case .analyzing: return "Analyzing"
        case .analyzed: return "Analyzed"
        case .failed: return "Failed"
        }
    }
}

// MARK: - VideoAnalysis

struct VideoAnalysis: Codable, Sendable {
    var fillerWordCount: Int
    var fillerWords: [String: Int]
    var wordsPerMinute: Double
    var pacingAssessment: String
    var contentFeedback: String
    var confidenceRating: Int
    var improvements: [String]

    static let empty = VideoAnalysis(
        fillerWordCount: 0,
        fillerWords: [:],
        wordsPerMinute: 0,
        pacingAssessment: "",
        contentFeedback: "",
        confidenceRating: 0,
        improvements: []
    )
}

// MARK: - VideoRecording (GRDB Model)

struct VideoRecording: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    var id: String
    var title: String
    var mode: String
    var filePath: String
    var thumbnailPath: String
    var duration: Double
    var fileSize: Int64
    var transcriptJSON: String
    var analysisJSON: String
    var tags: String
    var applicationId: String?
    var status: String
    var createdAt: String
    var updatedAt: String

    static let databaseTableName = "videoRecordings"

    init(
        id: String = UUID().uuidString,
        title: String = "",
        mode: VideoRecordingMode = .cameraOnly,
        filePath: String = "",
        thumbnailPath: String = "",
        duration: Double = 0,
        fileSize: Int64 = 0,
        transcriptJSON: String = "[]",
        analysisJSON: String = "{}",
        tags: String = "",
        applicationId: String? = nil,
        status: VideoRecordingStatus = .recording,
        createdAt: String = CachedFormatters.iso8601.string(from: Date()),
        updatedAt: String = CachedFormatters.iso8601.string(from: Date())
    ) {
        self.id = id
        self.title = title
        self.mode = mode.rawValue
        self.filePath = filePath
        self.thumbnailPath = thumbnailPath
        self.duration = duration
        self.fileSize = fileSize
        self.transcriptJSON = transcriptJSON
        self.analysisJSON = analysisJSON
        self.tags = tags
        self.applicationId = applicationId
        self.status = status.rawValue
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // MARK: - Decoded Accessors

    var recordingMode: VideoRecordingMode {
        VideoRecordingMode(rawValue: mode) ?? .cameraOnly
    }

    var recordingStatus: VideoRecordingStatus {
        VideoRecordingStatus(rawValue: status) ?? .failed
    }

    var decodedTranscript: [TranscriptSegment] {
        guard let data = transcriptJSON.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([TranscriptSegment].self, from: data)) ?? []
    }

    var decodedAnalysis: VideoAnalysis? {
        guard !analysisJSON.isEmpty, analysisJSON != "{}",
              let data = analysisJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(VideoAnalysis.self, from: data)
    }

    var tagList: [String] {
        tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var formattedDuration: String {
        let total = Int(duration)
        let mins = total / 60
        let secs = total % 60
        if mins == 0 { return "\(secs)s" }
        return secs > 0 ? "\(mins)m \(secs)s" : "\(mins)m"
    }

    var formattedFileSize: String {
        let mb = Double(fileSize) / 1_048_576
        if mb < 1 {
            return String(format: "%.0f KB", mb * 1024)
        }
        return String(format: "%.1f MB", mb)
    }

    var videoURL: URL? {
        RecordingPath.url(for: filePath)
    }

    var thumbnailURL: URL? {
        RecordingPath.url(for: thumbnailPath)
    }
}
