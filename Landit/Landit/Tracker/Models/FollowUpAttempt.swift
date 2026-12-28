import Foundation
import GRDB

/// One row per drafted follow-up email. Captures the full lifecycle from
/// LLM draft → Gmail compose open → user confirmation (sent / not yet / discard).
///
/// Intentionally **no** foreign key on `applicationId` — if the parent
/// application gets deleted we keep the history (soft link) rather than
/// cascading and losing audit trail. The view layer joins on id and
/// tolerates missing parents.
struct FollowUpAttempt: Codable, Identifiable, Sendable, Equatable {
    var id: String
    var applicationId: String
    var company: String
    var role: String
    var tone: String             // polite | direct | warm | quick
    var subject: String
    var body: String
    var recipientEmail: String
    var status: String           // drafted | opened | sent | discarded
    var draftedAt: String
    var openedAt: String?
    var confirmedSentAt: String?
    var userConfirmed: Bool
    var aiProvider: String
    var aiModel: String

    enum Status: String, CaseIterable, Sendable {
        case drafted
        case opened      // user clicked "Open in Gmail"
        case sent        // user confirmed they sent it
        case discarded   // user threw it away
    }

    enum Tone: String, CaseIterable, Sendable {
        case polite
        case direct
        case warm
        case quick

        var displayName: String {
            switch self {
            case .polite: return "Polite check-in"
            case .direct: return "Direct ask"
            case .warm:   return "Warm nudge"
            case .quick:  return "Quick ping"
            }
        }

        var promptHint: String {
            switch self {
            case .polite:
                return "Courteous, professional. Acknowledge they're busy. 3-4 sentences max."
            case .direct:
                return "Confident, clear ask for a status update. No filler. 2-3 sentences."
            case .warm:
                return "Friendly, a touch of personality, reference enthusiasm for the role. 3-5 sentences."
            case .quick:
                return "Ultra short. Just a gentle bump. 1-2 sentences."
            }
        }
    }

    static func new(
        applicationId: String,
        company: String,
        role: String,
        tone: Tone,
        subject: String,
        body: String,
        recipientEmail: String = "",
        aiProvider: String = "",
        aiModel: String = ""
    ) -> FollowUpAttempt {
        FollowUpAttempt(
            id: UUID().uuidString,
            applicationId: applicationId,
            company: company,
            role: role,
            tone: tone.rawValue,
            subject: subject,
            body: body,
            recipientEmail: recipientEmail,
            status: Status.drafted.rawValue,
            draftedAt: CachedFormatters.iso8601.string(from: Date()),
            openedAt: nil,
            confirmedSentAt: nil,
            userConfirmed: false,
            aiProvider: aiProvider,
            aiModel: aiModel
        )
    }
}

extension FollowUpAttempt: FetchableRecord, PersistableRecord {
    static let databaseTableName = "followUpAttempts"
}
