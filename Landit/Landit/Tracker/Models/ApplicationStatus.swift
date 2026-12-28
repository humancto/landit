import SwiftUI

enum ApplicationStatus: String, CaseIterable, Codable, Sendable {
    case discovered
    case matched
    case applied
    case skipped
    case failed
    case interviewing
    case offer
    case rejected
    case withdrawn
    case archived
    case ignored

    var allowedTransitions: [ApplicationStatus] {
        switch self {
        // A user may apply directly from discovery without waiting for an AI
        // score. The submission action is authoritative and should not fail
        // merely because the optional matching step was skipped.
        case .discovered: return [.matched, .applied, .skipped, .ignored]
        case .matched: return [.applied, .skipped, .ignored]
        case .applied: return [.interviewing, .rejected, .withdrawn, .archived]
        case .interviewing: return [.offer, .rejected, .withdrawn]
        case .offer: return [.archived, .withdrawn]
        case .skipped: return [.discovered, .archived]
        case .failed: return [.archived]
        case .rejected: return [.archived]
        case .withdrawn: return [.archived]
        case .archived: return []
        case .ignored: return [.archived]
        }
    }

    func canTransition(to target: ApplicationStatus) -> Bool {
        allowedTransitions.contains(target)
    }

    var displayName: String {
        switch self {
        case .discovered: return "Discovered"
        case .matched: return "Matched"
        case .applied: return "Applied"
        case .skipped: return "Skipped"
        case .failed: return "Failed"
        case .interviewing: return "Interviewing"
        case .offer: return "Offer"
        case .rejected: return "Rejected"
        case .withdrawn: return "Withdrawn"
        case .archived: return "Archived"
        case .ignored: return "Ignored"
        }
    }

    var color: Color {
        switch self {
        case .discovered: return .landitBlue
        case .matched: return .landitGreen
        case .applied: return .landitPurple
        case .interviewing: return .landitOrange
        case .offer: return .landitGreen
        case .skipped, .ignored, .archived: return .landitTextTertiary
        case .failed, .rejected, .withdrawn: return .landitRed
        }
    }
}
