// Company slug database — loaded from embedded JSON resources
// Data source: github.com/Feashliaa/job-board-aggregator
// Greenhouse: ~8K | Lever: ~4.3K | Ashby: ~2.8K companies

import Foundation

enum ATSPlatform: String, CaseIterable, Sendable, Hashable {
    case greenhouse
    case lever
    case ashby

    var displayName: String {
        switch self {
        case .greenhouse: return "Greenhouse"
        case .lever: return "Lever"
        case .ashby: return "Ashby"
        }
    }
}

struct CompanySlug: Identifiable, Sendable, Hashable {
    let id: String
    let slug: String
    let name: String
    let platform: ATSPlatform

    init(slug: String, name: String, platform: ATSPlatform) {
        self.id = "\(platform.rawValue)_\(slug)"
        self.slug = slug
        self.name = name
        self.platform = platform
    }
}

enum CompanyDatabase {

    // MARK: - Search

    /// Search companies by name or slug, returns top matches
    static func search(_ query: String, limit: Int = 20) -> [CompanySlug] {
        let q = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }

        struct ScoredMatch {
            let company: CompanySlug
            let score: Int
        }

        var matches: [ScoredMatch] = []
        for company in allCompanies {
            let nameLower = company.name.lowercased()
            let slugLower = company.slug.lowercased()
            var score = 0
            if nameLower == q || slugLower == q { score = 100 }
            else if nameLower.hasPrefix(q) || slugLower.hasPrefix(q) { score = 90 }
            else if nameLower.contains(q) || slugLower.contains(q) { score = 60 }
            else { continue }
            // Boost shorter names (more likely to be the "real" match)
            if company.name.count < 15 { score += 5 }
            matches.append(ScoredMatch(company: company, score: score))
        }
        return matches
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map(\.company)
    }

    // MARK: - URL Detection

    /// Detect ATS platform and slug from a career page URL
    static func detectFromURL(_ urlString: String) -> CompanySlug? {
        let url = urlString.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        if url.contains("greenhouse.io/") {
            let parts = url.components(separatedBy: "greenhouse.io/")
            if let slugPart = parts.last?.components(separatedBy: "/").first?.components(separatedBy: "?").first,
               !slugPart.isEmpty {
                let slug = slugPart.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = greenhouseCompanies.first { $0.slug == slug }?.name ?? slug
                return CompanySlug(slug: slug, name: name, platform: .greenhouse)
            }
        }

        if url.contains("lever.co/") {
            let parts = url.components(separatedBy: "lever.co/")
            if let slugPart = parts.last?.components(separatedBy: "/").first?.components(separatedBy: "?").first,
               !slugPart.isEmpty {
                let slug = slugPart.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = leverCompanies.first { $0.slug == slug }?.name ?? slug
                return CompanySlug(slug: slug, name: name, platform: .lever)
            }
        }

        if url.contains("ashbyhq.com/") {
            let parts = url.components(separatedBy: "ashbyhq.com/")
            if let slugPart = parts.last?.components(separatedBy: "/").first?.components(separatedBy: "?").first,
               !slugPart.isEmpty {
                let slug = slugPart.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = ashbyCompanies.first { $0.slug == slug }?.name ?? slug
                return CompanySlug(slug: slug, name: name, platform: .ashby)
            }
        }

        return nil
    }

    // MARK: - Data (lazy-loaded from JSON resources)

    static let allCompanies: [CompanySlug] = greenhouseCompanies + leverCompanies + ashbyCompanies

    static let greenhouseCompanies: [CompanySlug] = loadSlugs(resource: "greenhouse_slugs", platform: .greenhouse)
    static let leverCompanies: [CompanySlug] = loadSlugs(resource: "lever_slugs", platform: .lever)
    static let ashbyCompanies: [CompanySlug] = loadSlugs(resource: "ashby_slugs", platform: .ashby)

    // MARK: - Loading

    private final class ResourceAnchor {}

    private static func loadSlugs(resource: String, platform: ATSPlatform) -> [CompanySlug] {
        // Try Bundle.main first (packaged .app)
        if let url = Bundle.main.url(forResource: resource, withExtension: "json"),
           let slugs = parseSlugs(url: url, platform: platform) {
            return slugs
        }

        // SwiftPM puts the bundle next to the test bundle or CLI binary.
        // Packaged builds must read only their own signed resources.
        let main = Bundle.main.bundleURL
        var roots = [main.appendingPathComponent("Contents/Resources")]
        if main.pathExtension != "app" {
            roots.append(Bundle(for: ResourceAnchor.self).bundleURL.deletingLastPathComponent())
            roots.append(main)
        }
        for root in roots {
            let url = root.appendingPathComponent("Landit_Landit.bundle/\(resource).json")
            if let slugs = parseSlugs(url: url, platform: platform) { return slugs }
        }
        return []
    }

    private static func parseSlugs(url: URL, platform: ATSPlatform) -> [CompanySlug]? {
        guard let data = try? Data(contentsOf: url),
              let slugs = try? JSONDecoder().decode([String].self, from: data) else {
            return nil
        }
        return slugs.compactMap { slug in
            guard slug.count >= 2, !slug.allSatisfy(\.isNumber) else { return nil }
            let name = slugToName(slug)
            return CompanySlug(slug: slug, name: name, platform: platform)
        }
    }

    /// Convert a slug like "stripe-inc" to "Stripe"
    private static func slugToName(_ slug: String) -> String {
        var s = slug
        // Remove common suffixes
        for suffix in ["-careers", "-jobs", "careers", "jobs", "-inc", "-co", "-hq", "-io"] {
            if s.hasSuffix(suffix) && s.count > suffix.count + 2 {
                s = String(s.dropLast(suffix.count))
            }
        }
        // Replace separators, title case
        let words = s.replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
            .map(String.init)

        let acronyms: Set<String> = ["ai", "io", "hq", "hr", "uk", "us", "ml", "ar", "vr", "api", "aws", "ibm"]
        return words.map { word in
            if acronyms.contains(word.lowercased()) { return word.uppercased() }
            if word.count <= 2 && word.allSatisfy(\.isLetter) { return word.uppercased() }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}

/// Keep manual picks separate from background discovery. An empty saved list
/// is an explicit clear, while no saved list falls back to the existing profile.
enum CompanyBoardPreferences {
    private static let key = "landit.companyBoards.v1"
    private static let scheduleKey = "landit.companyBoards.scheduled"

    static func load(from defaults: UserDefaults, scheduled: Bool) -> [String: [String]]? {
        if scheduled && !defaults.bool(forKey: scheduleKey) { return nil }
        return defaults.dictionary(forKey: key) as? [String: [String]]
    }

    static func save(_ companies: [CompanySlug], scheduled: Bool, to defaults: UserDefaults) {
        let boards = Dictionary(grouping: companies, by: { $0.platform.rawValue }).mapValues { $0.map(\.slug) }
        defaults.set(boards, forKey: key)
        defaults.set(scheduled, forKey: scheduleKey)
    }

    static func resolve(_ boards: [String: [String]]) -> [CompanySlug] {
        ATSPlatform.allCases.flatMap { platform in
            (boards[platform.rawValue] ?? []).map { slug in
                CompanyDatabase.allCompanies.first { $0.platform == platform && $0.slug == slug }
                    ?? CompanySlug(slug: slug, name: slug, platform: platform)
            }
        }
    }
}
