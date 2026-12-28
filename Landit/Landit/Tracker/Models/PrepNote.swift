import Foundation
import GRDB

struct PrepNote: Codable, Identifiable, Sendable {
    var id: String
    var applicationId: String
    var noteType: String  // research, talking_points, questions, general
    var content: String
    var createdAt: String?
    var updatedAt: String?
}

extension PrepNote: FetchableRecord, PersistableRecord {
    static let databaseTableName = "prepNotes"
}

enum PrepNoteType: String, CaseIterable, Sendable {
    case research
    case talkingPoints = "talking_points"
    case questions
    case general
}
