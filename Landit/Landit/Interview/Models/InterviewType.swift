import Foundation

enum InterviewType: String, CaseIterable, Codable, Sendable, Identifiable {
    case behavioral
    case technical
    case systemDesign = "system_design"
    case coding

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .behavioral: return "Behavioral"
        case .technical: return "Technical"
        case .systemDesign: return "System Design"
        case .coding: return "Coding"
        }
    }

    var icon: String {
        switch self {
        case .behavioral: return "person.bubble"
        case .technical: return "wrench.and.screwdriver"
        case .systemDesign: return "cpu"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        }
    }
}
