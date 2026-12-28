import Foundation

struct JobDeduplicator: Sendable {
    /// Jaccard similarity threshold — set HIGH (0.85) to be conservative.
    /// We'd rather show a near-duplicate than accidentally hide a good job.
    private static let similarityThreshold = 0.85

    /// Filler words to strip before comparison (NOT level indicators — those matter)
    private static let fillerWords: Set<String> = [
        "of", "the", "a", "an", "and", "&", "-", "/", "at", "in", "for", "with",
    ]

    /// Known company aliases → canonical name
    /// This prevents "Meta" and "Meta Platforms" from being treated as different companies
    private static let companyAliases: [String: String] = [
        "meta": "meta",
        "metaplatforms": "meta",
        "metaplatformsinc": "meta",
        "facebook": "meta",
        "facebookinc": "meta",
        "google": "google",
        "alphabet": "google",
        "alphabetinc": "google",
        "amazon": "amazon",
        "amazoncom": "amazon",
        "amazoncominc": "amazon",
        "amazonwebservices": "amazon",
        "aws": "amazon",
        "microsoft": "microsoft",
        "microsoftcorp": "microsoft",
        "microsoftcorporation": "microsoft",
        "apple": "apple",
        "appleinc": "apple",
        "netflix": "netflix",
        "netflixinc": "netflix",
        "stripe": "stripe",
        "stripeinc": "stripe",
        "airbnb": "airbnb",
        "airbnbinc": "airbnb",
        "uber": "uber",
        "ubertechnologies": "uber",
        "ubertechnologiesinc": "uber",
        "lyft": "lyft",
        "lyftinc": "lyft",
        "salesforce": "salesforce",
        "salesforceinc": "salesforce",
        "coinbase": "coinbase",
        "coinbaseinc": "coinbase",
        "coinbaseglobal": "coinbase",
        "spotify": "spotify",
        "spotifytechnology": "spotify",
        "snap": "snap",
        "snapinc": "snap",
        "snapchat": "snap",
        "twitter": "x",
        "xcorp": "x",
        "jpmorgan": "jpmorgan",
        "jpmorganchase": "jpmorgan",
        "jpmorganchaseco": "jpmorgan",
        "goldmansachs": "goldmansachs",
        "goldmansachsco": "goldmansachs",
        "goldmansachsgroupinc": "goldmansachs",
    ]

    /// Suffixes to strip from company names before normalization
    private static let companySuffixes: [String] = [
        "inc", "llc", "ltd", "corp", "corporation", "co", "company",
        "group", "holdings", "technologies", "technology", "solutions",
    ]

    /// Minimum word count for title-based fuzzy dedup to apply.
    /// Short titles ("Software Engineer" = 2 words) collapse across sites
    /// even when they point to genuinely different postings. For those we
    /// ONLY trust URL dedup.
    private static let fuzzyDedupMinWords = 4

    /// Platform ranking for tie-breaking — when two jobs collapse, keep the
    /// one from the higher-priority source (LinkedIn > Greenhouse > Lever >
    /// Ashby > Indeed). LinkedIn has the richest
    /// metadata so we prefer it.
    private static let platformPriority: [String: Int] = [
        "jobspy_linkedin": 100,
        "linkedin": 100,
        "greenhouse": 95,
        "lever": 95,
        "ashby": 95,
        "himalayas": 92,
        "jobspy_indeed": 70,
        "indeed": 70,
        "adzuna": 55,
        "remoteok": 50,
        "hackernews": 45,
        "careerpage": 65,
    ]

    private static func priority(_ platform: String) -> Int {
        platformPriority[platform.lowercased()] ?? 40
    }

    func deduplicate(_ jobs: [DiscoveredJob], preferring preferredIDs: Set<String> = []) -> [DiscoveredJob] {
        // Pre-sort by platform priority so when we hit a collision, the
        // first-seen entry is the higher-quality source. This turns
        // last-write-wins into first-write-wins-by-priority.
        let sorted = jobs.sorted { lhs, rhs in
            let preferLeft = preferredIDs.contains(lhs.id)
            if preferLeft != preferredIDs.contains(rhs.id) { return preferLeft }
            return Self.priority(lhs.platform) > Self.priority(rhs.platform)
        }

        var unique: [DiscoveredJob] = []
        var seenURLs = Set<String>()
        // Track title sets by company for fuzzy dedup (long titles only).
        var titleSets: [(words: Set<String>, company: String)] = []

        for job in sorted {
            // Strategy 1: URL dedup — same URL (normalized) means same job.
            // This is the primary signal: if two postings resolve to the same
            // apply URL, they're genuinely the same job regardless of title.
            //
            // Compute BOTH normalized URLs up-front before touching `seenURLs`,
            // otherwise the job self-collides when applyUrl == url (the insert
            // of applyUrl makes the url check look like a dupe).
            var candidateURLs: [String] = []
            if let url = job.applyUrl, !url.isEmpty {
                candidateURLs.append(Self.normalizeURL(url))
            }
            if let url = job.url, !url.isEmpty {
                let norm = Self.normalizeURL(url)
                if !candidateURLs.contains(norm) {
                    candidateURLs.append(norm)
                }
            }
            let urlDupe = candidateURLs.contains { seenURLs.contains($0) }
            if urlDupe { continue }
            for norm in candidateURLs { seenURLs.insert(norm) }

            // Strategy 2: Fuzzy title + company match — ONLY for titles with
            // enough specificity. Short titles ("Software Engineer") are not
            // a reliable signal because a single company may post many
            // distinct roles under the same generic title. We rely on URL
            // dedup for those and let both entries through.
            let titleWords = normalizeTitle(job.title)
            if titleWords.count >= Self.fuzzyDedupMinWords {
                let companyNorm = normalizeCompany(job.company)
                let isDupe = titleSets.contains { existing in
                    existing.company == companyNorm &&
                    Self.jaccardSimilarity(existing.words, titleWords) >= Self.similarityThreshold
                }
                if isDupe { continue }
                titleSets.append((words: titleWords, company: companyNorm))
            }

            unique.append(job)
        }

        return unique
    }

    /// Normalize a job title into a word set for Jaccard comparison.
    /// KEEPS level indicators (Senior, Staff, Lead) — these are meaningful differences.
    private func normalizeTitle(_ title: String) -> Set<String> {
        let cleaned = title
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9\\s]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        let words = cleaned.split(separator: " ").map(String.init)
        let filtered = words.filter { word in
            !Self.fillerWords.contains(word) && word.count >= 2
        }

        return Set(filtered)
    }

    /// Normalize company name — strip suffixes, resolve aliases
    private func normalizeCompany(_ company: String) -> String {
        var stripped = company
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)

        // Strip known suffixes
        for suffix in Self.companySuffixes {
            if stripped.hasSuffix(suffix) && stripped.count > suffix.count {
                stripped = String(stripped.dropLast(suffix.count))
            }
        }

        // Check alias map
        return Self.companyAliases[stripped] ?? stripped
    }

    /// Normalize URL for dedup — strip tracking params, trailing slashes
    static func normalizeURL(_ url: String) -> String {
        guard var components = URLComponents(string: url) else { return url }
        // Some feeds link to the application form and others to the job page.
        // Only collapse these known host-specific paths, keeping requisition IDs.
        if let host = components.host?.lowercased() {
            components.host = host
            if host == "boards.greenhouse.io" { components.host = "job-boards.greenhouse.io" }
            let parts = components.path.split(separator: "/")
            if parts.count == 3,
               (host == "jobs.ashbyhq.com" && parts.last == "application") ||
               (host == "jobs.lever.co" && parts.last == "apply") {
                components.path = "/" + parts.prefix(2).joined(separator: "/")
            }
        }
        // Remove common tracking query params
        let trackingParams: Set<String> = [
            "utm_source", "utm_medium", "utm_campaign", "utm_content", "utm_term",
            "ref", "source", "from", "gh_src", "lever_source",
        ]
        components.queryItems = components.queryItems?.filter { !trackingParams.contains($0.name) }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        // Strip trailing slash
        var result = components.string ?? url
        if result.hasSuffix("/") { result = String(result.dropLast()) }
        return result
    }

    /// Jaccard similarity: |A ∩ B| / |A ∪ B|
    private static func jaccardSimilarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty || !b.isEmpty else { return 1.0 }
        let intersection = a.intersection(b).count
        let union = a.union(b).count
        return Double(intersection) / Double(union)
    }
}
