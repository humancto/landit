import SwiftUI

enum GraphNodeType: String, Codable, CaseIterable, Sendable {
    case user
    case company
    case role
    case skill
    case contact
    case application
    case interview
    case offer

    var label: String {
        switch self {
        case .user: return "You"
        case .company: return "Companies"
        case .role: return "Roles"
        case .skill: return "Skills"
        case .contact: return "Contacts"
        case .application: return "Applications"
        case .interview: return "Interviews"
        case .offer: return "Offers"
        }
    }

    var color: Color {
        switch self {
        case .user: return .landitBlue
        case .company: return .landitBlue
        case .role: return .landitOrange
        case .skill: return .landitGreen
        case .contact: return .landitPurple
        case .application: return .landitYellow
        case .interview: return .landitRed
        case .offer: return .landitGreen
        }
    }

    var radius: CGFloat {
        switch self {
        case .user: return 30
        case .offer: return 14
        case .company, .role: return 12
        case .contact: return 11
        case .application, .interview, .skill: return 10
        }
    }

    var icon: String {
        switch self {
        case .user: return "person.circle"
        case .company: return "building.2"
        case .role: return "briefcase"
        case .skill: return "star"
        case .contact: return "person"
        case .application: return "doc.text"
        case .interview: return "mic"
        case .offer: return "dollarsign.circle"
        }
    }
}

struct GraphNode: Identifiable, Sendable {
    let id: String
    let label: String
    let type: GraphNodeType
    var position: CGPoint
    var velocity: CGPoint = .zero
    var isPinned: Bool = false
    let metadata: [String: String]
}
