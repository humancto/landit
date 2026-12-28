import Foundation

enum RelationshipType: String, Codable, Sendable {
    case appliedTo = "applied_to"
    case hasSkill = "has_skill"
    case targetRole = "target_role"
    case knowsContact = "knows_contact"
    case interviewedAt = "interviewed_at"
    case receivedOffer = "received_offer"
    case worksAt = "works_at"
    case contactFor = "contact_for"
    case referredBy = "referred_by"
    case requiresSkill = "requires_skill"
    case discovered = "discovered"

    /// Short label shown on the edge in the graph
    var label: String {
        switch self {
        case .appliedTo: return "applied"
        case .hasSkill: return "skill"
        case .targetRole: return "targets"
        case .knowsContact: return "knows"
        case .interviewedAt: return "interviewed"
        case .receivedOffer: return "offer"
        case .worksAt: return "works at"
        case .contactFor: return "contact"
        case .referredBy: return "referred"
        case .requiresSkill: return "needs"
        case .discovered: return "found"
        }
    }
}

struct GraphEdge: Identifiable, Sendable {
    let id: String
    let sourceId: String
    let targetId: String
    let relationship: RelationshipType
    var weight: Double = 1.0
}
