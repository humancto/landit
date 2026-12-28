import SwiftUI

// MARK: - Note Type Extensions

extension PrepNoteType {
    var displayName: String {
        switch self {
        case .research: return "Research"
        case .talkingPoints: return "Talking Points"
        case .questions: return "Questions"
        case .general: return "General"
        }
    }

    var icon: String {
        switch self {
        case .research: return "magnifyingglass"
        case .talkingPoints: return "quote.bubble"
        case .questions: return "questionmark.circle"
        case .general: return "note.text"
        }
    }

    var tint: Color {
        switch self {
        case .research: return .landitBlue
        case .talkingPoints: return .landitPurple
        case .questions: return .landitOrange
        case .general: return .landitGreen
        }
    }
}
