import Foundation

/// Applicant Tracking Systems we know how to fill.
///
/// Order matters for detection precedence: we match by URL host first, then
/// fall back to embedded-iframe detection inside the assist-apply WebView
/// (some companies host an iframe'd Greenhouse form on their own career page).
enum ATSKind: String, Sendable {
    case greenhouse      // boards.greenhouse.io / job-boards.greenhouse.io
    case lever           // jobs.lever.co
    case ashby           // jobs.ashbyhq.com
    case workday         // *.myworkdayjobs.com / wd*.myworkday.com
    case workable        // apply.workable.com
    case smartrecruiters // jobs.smartrecruiters.com
    case bamboohr        // *.bamboohr.com/careers
    case jobvite         // jobs.jobvite.com
    case taleo           // *.taleo.net (legacy Oracle)
    case icims           // careers-*.icims.com
    case lighthouse      // app.lighthouse-hrm... (placeholder for others)
    case unknown

    /// Human-readable name for the UI.
    var displayName: String {
        switch self {
        case .greenhouse:      return "Greenhouse"
        case .lever:           return "Lever"
        case .ashby:           return "Ashby"
        case .workday:         return "Workday"
        case .workable:        return "Workable"
        case .smartrecruiters: return "SmartRecruiters"
        case .bamboohr:        return "BambooHR"
        case .jobvite:         return "Jobvite"
        case .taleo:           return "Taleo"
        case .icims:           return "iCIMS"
        case .lighthouse:      return "Lighthouse"
        case .unknown:         return "Unknown"
        }
    }

    /// Whether Landit has a hand-written fill script for this ATS.
    /// Users can still open other ATS forms in the assist window, but only
    /// these will auto-populate. Greenhouse and Lever are the safe, stable
    /// bets because they have public, documented form structures.
    var hasFillScript: Bool {
        switch self {
        case .greenhouse, .lever, .ashby: return true
        default: return false
        }
    }

    /// Whether this ATS is known to be hostile to automated flows (bot
    /// detection, Cloudflare challenges, aggressive rate limits). Phase C
    /// Playwright adapter MUST refuse to run on these — the ban risk falls
    /// back on the user's real email and damages their job hunt.
    var isHostile: Bool {
        switch self {
        case .workday, .taleo, .icims: return true
        default: return false
        }
    }
}

/// Detects which ATS is serving a given URL. Used at Assist Apply time to
/// decide which fill script to inject.
enum ATSDetector {
    /// Detect from a URL alone, without loading it. Fast path for list UIs
    /// that want to show a "Fillable" / "Manual only" badge next to each job.
    static func detect(url: URL) -> ATSKind {
        guard let host = url.host?.lowercased() else { return .unknown }
        return detect(host: host, path: url.path.lowercased())
    }

    /// Detect from a raw URL string. Returns `.unknown` if the string can't
    /// be parsed as a URL.
    static func detect(urlString: String) -> ATSKind {
        guard let url = URL(string: urlString) else { return .unknown }
        return detect(url: url)
    }

    /// Core detection logic — split out so tests can exercise it without
    /// building URL instances.
    static func detect(host: String, path: String) -> ATSKind {
        let normalizedHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Greenhouse — three hostnames in the wild
        if hostMatches(normalizedHost, "greenhouse.io") {
            return .greenhouse
        }

        // Lever — jobs.lever.co/<slug>/<id>
        if hostMatches(normalizedHost, "lever.co") {
            return .lever
        }

        // Ashby — jobs.ashbyhq.com/<slug>
        if hostMatches(normalizedHost, "ashbyhq.com") || hostMatches(normalizedHost, "ashby.hq") {
            return .ashby
        }

        // Workday — several patterns:
        //   *.myworkdayjobs.com
        //   wd1.myworkday.com, wd5.myworkdaysite.com
        //   *.myworkday.com
        if hostMatches(normalizedHost, "myworkdayjobs.com")
            || hostMatches(normalizedHost, "myworkday.com")
            || hostMatches(normalizedHost, "myworkdaysite.com")
            || hostMatches(normalizedHost, "wd1.workdayjobs.com") {
            return .workday
        }

        // Workable
        if hostMatches(normalizedHost, "workable.com") {
            return .workable
        }

        // SmartRecruiters
        if hostMatches(normalizedHost, "smartrecruiters.com") || hostMatches(normalizedHost, "smrt.io") {
            return .smartrecruiters
        }

        // BambooHR
        if hostMatches(normalizedHost, "bamboohr.com") {
            return .bamboohr
        }

        // Jobvite
        if hostMatches(normalizedHost, "jobvite.com") {
            return .jobvite
        }

        // Taleo (legacy Oracle)
        if hostMatches(normalizedHost, "taleo.net") {
            return .taleo
        }

        // iCIMS
        if hostMatches(normalizedHost, "icims.com") {
            return .icims
        }

        return .unknown
    }

    /// Playwright is allowed to send answer data only to the known ATS host
    /// family that the user selected. This blocks malformed or malicious URLs
    /// from receiving the answer vault through the browser helper.
    static func isCompatibleApplicationURL(_ url: URL, with ats: ATSKind) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host else { return false }
        let normalizedHost = host.lowercased()

        switch ats {
        case .greenhouse: return hostMatches(normalizedHost, "greenhouse.io")
        case .lever: return hostMatches(normalizedHost, "lever.co")
        case .ashby: return hostMatches(normalizedHost, "ashbyhq.com") || hostMatches(normalizedHost, "ashby.hq")
        default: return false
        }
    }

    private static func hostMatches(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix(".\(domain)")
    }
}
