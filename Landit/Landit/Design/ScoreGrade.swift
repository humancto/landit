import SwiftUI

/// Letter grade and tint for a 0-100 interview score.
///
/// The ranges match the helpers that used to live privately in
/// `SessionFeedbackView` and `RecordingPlaybackView`, including how
/// out-of-range values behave: anything above 100 or below 0 is "F" / red.
/// Callers that want clamping (the share card) clamp before calling.
enum ScoreGrade {
    static func letter(_ score: Int) -> String {
        switch score {
        case 90...100: return "A"
        case 80..<90: return "B"
        case 70..<80: return "C"
        case 60..<70: return "D"
        default: return "F"
        }
    }

    static func color(_ score: Int) -> Color {
        switch score {
        case 80...100: return .landitGreen
        case 60..<80: return .landitYellow
        default: return .landitRed
        }
    }
}
