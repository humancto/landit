import Foundation

enum InterviewMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case text
    case audioOnly = "audio_only"
    case audioVideo = "audio_video"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .text: return "Text Chat"
        case .audioOnly: return "Audio Only"
        case .audioVideo: return "Audio + Video"
        }
    }

    var icon: String {
        switch self {
        case .text: return "text.bubble"
        case .audioOnly: return "mic.fill"
        case .audioVideo: return "video.fill"
        }
    }

    var requiresGemini: Bool { self != .text }
}

struct InterviewConfig: Codable, Sendable {
    var type: InterviewType
    var difficulty: DifficultyLevel
    var language: SupportedLanguage
    var jobDescription: String
    var resumeContext: String
    var templateId: String?
    var mode: InterviewMode = .text
}
