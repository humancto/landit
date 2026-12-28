import SwiftUI

@MainActor @Observable
final class AppState {
    static let shared = AppState()
    var selectedSection: SidebarSection = .dashboard
    // Consumed once on navigation from a source's discovery results.
    var requestedCountdownID: String?
    var requestedJobsPlatform: String?
    var requestedJobID: String?
    var requestedJobStatus: ApplicationStatus?
    var prepareTab: PrepareTab = .resume
    var isOnboardingComplete: Bool = UserDefaults.standard.bool(forKey: "isOnboardingComplete") {
        didSet { UserDefaults.standard.set(isOnboardingComplete, forKey: "isOnboardingComplete") }
    }
    var isDarkMode: Bool = UserDefaults.standard.object(forKey: "isDarkMode") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isDarkMode, forKey: "isDarkMode") }
    }
    var showSplash: Bool = true
    func showJobs(status: ApplicationStatus? = nil, platform: String? = nil, id: String? = nil) {
        requestedJobsPlatform = platform
        requestedJobStatus = status
        requestedJobID = id
        selectedSection = .jobs
    }
}

enum PrepareTab: String, CaseIterable {
    case resume = "Resume"
    case coverLetter = "Cover Letter"
    case notes = "Notes"
    case files = "Files"
    case aiAnalysis = "AI Analysis"
}

enum SidebarSection: String, CaseIterable, Identifiable {
    // Overview
    case dashboard = "Dashboard"
    case contextGraph = "Context Graph"

    // Discover
    case jobs = "Jobs"
    case discovery = "Discovery"        // Sources + Scoring merged

    // Interview
    case upcoming = "Upcoming"
    case practice = "Practice"
    case record = "Record"
    case studio = "Studio"
    case coach = "Coach"

    // Track
    case pipeline = "Pipeline"
    case contacts = "Contacts"
    case followUps = "Follow-ups"
    case offers = "Offers"
    case housekeeping = "Cleanup"

    // Prepare (merged into single hub)
    case documents = "Documents"

    // Insights
    case insights = "Insights"         // Personal benchmarks + salary data

    // Settings
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dashboard: return "square.grid.2x2.fill"
        case .contextGraph: return "point.3.connected.trianglepath.dotted"
        case .jobs: return "briefcase.fill"
        case .discovery: return "sparkle.magnifyingglass"
        case .upcoming: return "calendar.badge.clock"
        case .practice: return "waveform.circle.fill"
        case .record: return "record.circle"
        case .studio: return "play.rectangle.on.rectangle.fill"
        case .coach: return "bubble.left.and.text.bubble.right.fill"
        case .pipeline: return "rectangle.split.3x1.fill"
        case .contacts: return "person.2.fill"
        case .followUps: return "bell.badge.fill"
        case .offers: return "dollarsign.circle.fill"
        case .housekeeping: return "sparkles.rectangle.stack.fill"
        case .documents: return "doc.richtext.fill"
        case .insights: return "chart.bar.xaxis.ascending"
        case .settings: return "gearshape.fill"
        }
    }

    var title: String {
        switch self {
        case .dashboard: return "Today"
        case .discovery: return "Find jobs"
        case .jobs: return "My jobs"
        case .record: return "Record a session"
        case .studio: return "Session library"
        case .contextGraph: return "Context graph"
        default: return rawValue
        }
    }

    var keywords: String {
        switch self {
        case .dashboard: return "home overview weekly review"
        case .discovery: return "search remote sources scoring himalayas jobspy"
        case .jobs: return "list apply saved shortlist notes"
        case .upcoming: return "interview calendar countdown"
        case .practice: return "mock interview live"
        case .record, .studio: return "video recording playback interview history feedback"
        case .coach: return "career chat"
        case .contacts: return "people recruiters"
        case .followUps: return "follow ups alerts reminders email"
        case .offers: return "compensation compare"
        case .housekeeping: return "housekeeping remove samples"
        case .documents: return "resume cover letter files notes prepare"
        case .insights: return "salary benchmarks"
        case .pipeline: return "applications board stages"
        case .contextGraph: return "companies connections"
        case .settings: return "profile providers api local ai automation backup export import notifications updates privacy"
        }
    }

    func matches(_ query: String) -> Bool {
        let haystack = title + " " + rawValue + " " + keywords
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
    }
}

enum SidebarGroup: String, CaseIterable {
    case overview = ""
    case search = "Search"
    case tracking = "Track"
    case interviews = "Prepare"
    case insights = "Explore"
    case tools = "Tools"

    var sections: [SidebarSection] {
        switch self {
        case .overview: return [.dashboard]
        case .search: return [.discovery, .jobs]
        case .tracking: return [.pipeline, .followUps, .contacts, .offers]
        case .interviews: return [.upcoming, .practice, .documents, .coach, .record, .studio]
        case .insights: return [.insights, .contextGraph]
        case .tools: return [.housekeeping, .settings]
        }
    }
}
