import Foundation
import GRDB

struct Contact: Codable, Identifiable, Sendable, Equatable {
    var id: String
    var name: String
    var company: String?
    var role: String?
    var linkedinUrl: String?
    var email: String?
    var phone: String?
    var connectionStatus: String
    var notes: String
    var lastContacted: String?
    var createdAt: String?
    var referredBy: String?
    var referralStatus: String
    var updatedAt: String?
    var thumbnailUrl: String?
}

extension Contact: FetchableRecord, PersistableRecord {
    static let databaseTableName = "contacts"
}

extension Contact {
    static func new(name: String, company: String? = nil, role: String? = nil) -> Contact {
        Contact(
            id: UUID().uuidString,
            name: name,
            company: company,
            role: role,
            connectionStatus: "none",
            notes: "",
            referralStatus: "none"
        )
    }
}

enum ConnectionStatus: String, CaseIterable, Sendable {
    case none
    case pending
    case connected
    case referred
}
