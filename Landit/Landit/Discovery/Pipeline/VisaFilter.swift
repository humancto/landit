import Foundation

struct VisaFilter: Sendable {
    /// Patterns that indicate NO sponsorship available
    static let noSponsorPatterns: [String] = [
        "no visa sponsorship",
        "not sponsor",
        "will not sponsor",
        "won't sponsor",
        "cannot sponsor",
        "unable to sponsor",
        "does not sponsor",
        "must be authorized to work in the u",
        "must be legally authorized",
        "must be a u.s. citizen",
        "must be us citizen",
        "us citizen or green card",
        "u.s. citizen or permanent resident",
        "permanent resident required",
        "citizen or permanent resident only",
        "no h1b",
        "no h-1b",
        "without sponsorship",
        "not eligible for visa",
        "without the need for sponsorship",
        "no immigration sponsorship",
        "not able to sponsor",
        "employment eligibility verification",
        "authorization to work in the united states is required",
        "must have unrestricted work authorization",
    ]

    /// Patterns that indicate YES sponsorship is available
    static let yesSponsorPatterns: [String] = [
        "visa sponsorship available",
        "visa sponsorship is available",
        "will sponsor",
        "h1b sponsor",
        "h-1b sponsor",
        "sponsorship provided",
        "open to sponsorship",
        "willing to sponsor",
        "we sponsor",
        "sponsorship available",
    ]

    /// Returns true if job should be EXCLUDED for this user's work authorization.
    /// Conservative approach: only exclude jobs that explicitly say "no sponsorship".
    /// If a job says nothing about visa, we keep it.
    static func shouldExclude(description: String, authorization: WorkAuthorization) -> Bool {
        // US citizens and green card holders don't need sponsorship filtering
        guard authorization.needsSponsorship else { return false }

        let text = description.lowercased()

        // Find the earliest match position for both categories
        let firstNoPos = noSponsorPatterns.compactMap { pattern -> String.Index? in
            text.range(of: pattern)?.lowerBound
        }.min()

        let firstYesPos = yesSponsorPatterns.compactMap { pattern -> String.Index? in
            text.range(of: pattern)?.lowerBound
        }.min()

        // If both signals present, the one appearing first in text wins
        if let noPos = firstNoPos, let yesPos = firstYesPos {
            return noPos < yesPos // "no" appears first → exclude
        }

        // Only "yes" signal → include
        if firstYesPos != nil { return false }

        // Only "no" signal → exclude
        if firstNoPos != nil { return true }

        // No signal either way → keep it (don't over-filter)
        return false
    }

    /// Checks a job description and returns a visa signal for display/scoring
    static func checkSignal(description: String) -> VisaSignal {
        let text = description.lowercased()

        let firstNoPos = noSponsorPatterns.compactMap { text.range(of: $0)?.lowerBound }.min()
        let firstYesPos = yesSponsorPatterns.compactMap { text.range(of: $0)?.lowerBound }.min()

        if let noPos = firstNoPos, let yesPos = firstYesPos {
            return noPos < yesPos ? .noSponsorship : .sponsorsVisa
        }
        if firstYesPos != nil { return .sponsorsVisa }
        if firstNoPos != nil { return .noSponsorship }
        return .unknown
    }
}

enum VisaSignal: String, Sendable {
    case sponsorsVisa = "sponsors_visa"
    case noSponsorship = "no_sponsorship"
    case unknown = "unknown"

    var displayName: String {
        switch self {
        case .sponsorsVisa: return "Sponsors Visa"
        case .noSponsorship: return "No Sponsorship"
        case .unknown: return "Not Specified"
        }
    }
}
