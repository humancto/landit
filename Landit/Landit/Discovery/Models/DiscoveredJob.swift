import Foundation

struct DiscoveredJob: Codable, Sendable, Identifiable {
    var id: String
    var title: String
    var company: String
    var location: String?
    var url: String?
    var applyUrl: String?
    var platform: String
    var description: String
    var department: String
    var metadata: [String: String]

    // Optional enrichment from source
    var datePosted: String?
    var salaryMin: Int?
    var salaryMax: Int?
}

/// Per-stage counts for the discovery pipeline funnel.
/// Lets the UI show exactly where jobs are being filtered out.
struct DiscoveryFunnel: Sendable {
    var raw: Int = 0           // total jobs returned by all sources
    var afterDedup: Int = 0    // after URL + fuzzy title dedup
    var afterLocation: Int = 0 // after LocationMatcher filter
    var afterVisa: Int = 0     // after visa sponsorship filter
    var afterSeen: Int = 0     // after already-seen + ignored filter (= new jobs)
    var saved: Int = 0         // actually persisted to DB
    var saveErrors: Int = 0    // save attempts that threw

    var droppedByDedup: Int { max(0, raw - afterDedup) }
    var droppedByLocation: Int { max(0, afterDedup - afterLocation) }
    var droppedByVisa: Int { max(0, afterLocation - afterVisa) }
    var droppedBySeen: Int { max(0, afterVisa - afterSeen) }
    var droppedBySave: Int { max(0, afterSeen - saved) }
}

struct DiscoveryConfig: Sendable {
    var queries: [String]
    var locations: [String]
    var distanceMiles: Int
    var resultsPerQuery: Int
    var remoteOnly: Bool
    var greenhouseSlugs: [String]
    var leverSlugs: [String]
    var ashbySlugs: [String]
    var customCareerPages: [String]
    var roleKeywords: [String]
}

// MARK: - Per-Source Result Tracking

struct SourceRunResult: Sendable {
    let sourceName: String
    let jobs: [DiscoveredJob]
    let status: SourceRunStatus
    let durationSeconds: Double
    let errorMessage: String?

    var jobCount: Int { jobs.count }
}

enum SourceRunStatus: Sendable {
    case success
    case failed
    case partial
    case retriedThenSuccess
    case retriedThenFailed
    case empty

    var displayName: String {
        switch self {
        case .success: return "Done"
        case .partial: return "Partial"
        case .failed: return "Failed"
        case .retriedThenSuccess: return "Retried"
        case .retriedThenFailed: return "Failed"
        case .empty: return "No Results"
        }
    }

    var isFailure: Bool {
        self == .failed || self == .retriedThenFailed
    }
}
