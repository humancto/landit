import Foundation
import GRDB

struct UserProfile: Codable, Sendable {
    var id: Int = 1
    var firstName: String
    var lastName: String
    var email: String
    var phone: String
    var location: String
    var linkedinUrl: String
    var githubUrl: String
    var portfolioUrl: String
    var currentRole: String
    var experienceYears: Int
    var targetRoles: JSONStringArray
    var skillsPrimary: JSONStringArray
    var skillsSecondary: JSONStringArray
    var idealJobDescription: String
    var resumePath: String
    var resumeText: String
    var minMatchScore: Int
    var remoteOnly: Bool
    var preferredLocations: JSONStringArray
    var excludedCompanies: JSONStringArray
    var favoriteCompanies: JSONStringArray
    var commonAnswers: String
    var greenhouseSlugs: JSONStringArray
    var leverSlugs: JSONStringArray
    var customCareerPages: JSONStringArray
    var searchQueries: JSONStringArray
    var searchLocations: JSONStringArray
    var searchDistanceMiles: Int
    var searchResultsPerQuery: Int
    var searchSalaryMin: Int
    var discoverIntervalHours: Int
    var scoreIntervalMinutes: Int
    var scheduleEnabled: Bool
    var maxApplicationsPerDay: Int
    var minDelaySeconds: Int
    var maxDelaySeconds: Int
    var workAuthorization: String
    var updatedAt: String?
}

extension UserProfile: FetchableRecord, PersistableRecord {
    static let databaseTableName = "userProfile"
}

extension UserProfile {
    var fullName: String {
        "\(firstName) \(lastName)".trimmingCharacters(in: .whitespaces)
    }

    var workAuth: WorkAuthorization {
        WorkAuthorization(rawValue: workAuthorization) ?? .usCitizen
    }
}

enum WorkAuthorization: String, CaseIterable, Codable, Sendable {
    case usCitizen = "us_citizen"
    case greenCard = "green_card"
    case h1bNeedSponsor = "h1b_need_sponsor"
    case eadOpt = "ead_opt"
    case other = "other"

    var displayName: String {
        switch self {
        case .usCitizen: return "US Citizen"
        case .greenCard: return "Green Card"
        case .h1bNeedSponsor: return "H-1B (Need Sponsorship)"
        case .eadOpt: return "EAD / OPT"
        case .other: return "Other"
        }
    }

    var needsSponsorship: Bool {
        self == .h1bNeedSponsor || self == .eadOpt
    }
}
