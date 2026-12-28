import Foundation
import GRDB

struct LanditDocument: Codable, Identifiable, Sendable {
    var id: String
    var applicationId: String
    var docType: String
    var filePath: String
    var fileName: String
    var createdAt: String?
}

extension LanditDocument: FetchableRecord, PersistableRecord {
    static let databaseTableName = "documents"
}

enum DocumentType: String, CaseIterable, Sendable {
    case coverLetter = "cover_letter"
    case offerLetter = "offer_letter"
    case contract = "contract"
    case resume = "resume"
    case reference = "reference"
    case other = "other"

    var displayName: String {
        switch self {
        case .coverLetter: return "Cover Letter"
        case .offerLetter: return "Offer Letter"
        case .contract: return "Contract"
        case .resume: return "Resume"
        case .reference: return "Reference"
        case .other: return "Other"
        }
    }

    var icon: String {
        switch self {
        case .coverLetter: return "doc.text"
        case .offerLetter: return "doc.text.fill"
        case .contract: return "signature"
        case .resume: return "doc.richtext"
        case .reference: return "person.text.rectangle"
        case .other: return "doc"
        }
    }

    var color: String {
        switch self {
        case .coverLetter: return "landitBlue"
        case .offerLetter: return "landitGreen"
        case .contract: return "landitPurple"
        case .resume: return "landitOrange"
        case .reference: return "landitYellow"
        case .other: return "landitTextSecondary"
        }
    }
}

actor DocumentStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func fetchAll() async throws -> [LanditDocument] {
        try await database.dbWriter.read { db in
            try LanditDocument.order(Column("createdAt").desc).fetchAll(db)
        }
    }

    func save(_ doc: LanditDocument) async throws {
        try await database.dbWriter.write { db in
            try doc.save(db)
        }
    }

    func delete(id: String) async throws {
        _ = try await database.dbWriter.write { db in
            try LanditDocument.deleteOne(db, key: id)
        }
    }
}
