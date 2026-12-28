import Foundation
import GRDB

struct Application: Codable, Identifiable, Sendable, Equatable {
    var id: String
    var title: String
    var company: String
    var platform: String
    var url: String?
    var applyUrl: String?
    var location: String?
    var description: String
    var department: String

    // Scoring
    var matchScore: Int?
    var reasoning: String?
    var coverLetter: String?
    var skillOverlap: String
    var missingSkills: String
    var redFlags: String
    var improveMatch: String

    // Status
    var status: String
    var appliedAt: String?
    var discoveredAt: String
    var lastActivity: String?

    // Follow-ups
    var followUpDate: String?
    var followUpCount: Int

    // Enrichment
    var salaryMin: Int?
    var salaryMax: Int?
    var datePosted: String?
    var source: String
    var notes: String
    var tags: String
    var tailoredResume: String
    var metadata: String
    var updatedAt: String?
}

extension Application: FetchableRecord, PersistableRecord {
    static let databaseTableName = "applications"
}

// MARK: - Display helpers (decode HTML entities from scraped data)

extension Application {
    var cleanTitle: String { HTMLCleaner.decodeEntities(title) }
    var cleanCompany: String { HTMLCleaner.decodeEntities(company) }
    var cleanLocation: String? {
        guard let loc = location, !loc.isEmpty else { return nil }
        return HTMLCleaner.decodeEntities(loc)
    }
    var cleanDescription: String { HTMLCleaner.decodeEntities(description) }
}

extension Application {
    static func new(
        id: String,
        title: String,
        company: String,
        platform: String,
        url: String? = nil,
        applyUrl: String? = nil,
        location: String? = nil,
        description: String = "",
        department: String = ""
    ) -> Application {
        Application(
            id: id,
            title: title,
            company: company,
            platform: platform,
            url: url,
            applyUrl: applyUrl,
            location: location,
            description: description,
            department: department,
            skillOverlap: "[]",
            missingSkills: "[]",
            redFlags: "[]",
            improveMatch: "",
            status: ApplicationStatus.discovered.rawValue,
            discoveredAt: CachedFormatters.iso8601.string(from: Date()),
            followUpCount: 0,
            source: "",
            notes: "",
            tags: "",
            tailoredResume: "",
            metadata: "{}"
        )
    }
}
