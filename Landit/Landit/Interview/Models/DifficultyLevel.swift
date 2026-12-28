import Foundation

enum DifficultyLevel: String, CaseIterable, Codable, Sendable, Identifiable {
    case junior
    case mid
    case senior
    case staff

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .junior: return "Junior"
        case .mid: return "Mid-Level"
        case .senior: return "Senior"
        case .staff: return "Staff"
        }
    }
}
