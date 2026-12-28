import Foundation

struct HimalayasSettings: Equatable, Sendable {
    var enabled = true
    var scheduled = false
    var country = "US"
    var order: Order = .relevant
    var seniority = ""
    var pages = 2

    enum Order: String, CaseIterable, Sendable {
        case relevant, recent, salaryDesc

        var label: String {
            switch self {
            case .relevant: return "Best match"
            case .recent: return "Recently updated"
            case .salaryDesc: return "Highest pay"
            }
        }
    }

    static let levels = ["Entry-level", "Mid-level", "Senior", "Manager", "Director", "Executive"]
    static let countries = Locale.Region.isoRegions.map(\.identifier).filter {
        $0.count == 2 && $0.allSatisfy(\.isLetter)
    }.sorted { displayName($0).localizedCaseInsensitiveCompare(displayName($1)) == .orderedAscending }

    static func displayName(_ code: String) -> String {
        code.isEmpty ? "Worldwide only" : Locale.current.localizedString(forRegionCode: code) ?? code
    }

    init(defaults: UserDefaults = .standard) {
        let prefix = "landit.himalayas."
        enabled = defaults.object(forKey: prefix + "enabled") as? Bool ?? true
        scheduled = defaults.bool(forKey: prefix + "scheduled")
        if let code = defaults.string(forKey: prefix + "country"), code.isEmpty || Self.countries.contains(code) {
            country = code
        }
        if let level = defaults.string(forKey: prefix + "seniority"), Self.levels.contains(level) { seniority = level }
        order = Order(rawValue: defaults.string(forKey: prefix + "order") ?? "") ?? .relevant
        if let count = defaults.object(forKey: prefix + "pages") as? Int { pages = min(3, max(1, count)) }
    }

    func save(to defaults: UserDefaults) {
        let prefix = "landit.himalayas."
        defaults.set(enabled, forKey: prefix + "enabled")
        defaults.set(scheduled, forKey: prefix + "scheduled")
        defaults.set(country, forKey: prefix + "country")
        defaults.set(seniority, forKey: prefix + "seniority")
        defaults.set(order.rawValue, forKey: prefix + "order")
        defaults.set(pages, forKey: prefix + "pages")
    }

    func active(for config: DiscoveryConfig, scheduled isScheduled: Bool) -> Bool {
        enabled && (!isScheduled || scheduled) && (config.remoteOnly || config.locations.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "remote"
        })
    }
}

struct HimalayasSource: JobSource {
    let name = "Himalayas"
    let isEnabled = true
    let allowsPipelineRetry = false
    let settings: HimalayasSettings
    var scheduled = false
    var client: HimalayasClient = .shared

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        try await discoverWithDiagnostics(config: config).jobs
    }

    func discoverWithDiagnostics(config: DiscoveryConfig) async throws -> DiscoveryBatch {
        guard settings.active(for: config, scheduled: scheduled), config.resultsPerQuery > 0 else {
            return DiscoveryBatch(jobs: [])
        }
        var seen = Set<String>()
        let roles = config.queries.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        let pageLimit = scheduled ? 1 : min(3, max(1, settings.pages))
        var remaining = Dictionary(uniqueKeysWithValues: roles.prefix(QueryExpander.maxUserQueries).map {
            ($0, min(config.resultsPerQuery, pageLimit * 20))
        })
        var warning: String? = roles.count > remaining.count ? "Himalayas searched the first five roles." : nil
        var jobs: [DiscoveredJob] = []
        var ids = Set<String>()
        var completed = 0

        // First page for each role before any second pages. A short page can
        // still have a successor. Only an empty page is the end of a search.
        for number in 1...pageLimit {
            for role in roles.prefix(QueryExpander.maxUserQueries) {
                try Task.checkCancellation()
                guard var needed = remaining[role], needed > 0 else { continue }
                do {
                    let page = try await client.page(searchURL(role: role, page: number))
                    try Task.checkCancellation()
                    completed += 1
                    if page.jobs.isEmpty { remaining[role] = 0; continue }
                    for row in page.jobs.prefix(20) {
                        guard let listing = row.value else {
                            warning = "Some Himalayas results were incomplete."
                            continue
                        }
                        guard let job = listing.job(country: settings.country),
                              !(await client.isClosed(listing.guid)),
                              ids.insert(job.id).inserted else { continue }
                        jobs.append(job)
                        needed -= 1
                        if needed == 0 { break }
                    }
                    remaining[role] = needed
                } catch {
                    try Task.checkCancellation()
                    let failure = error as? HimalayasError ?? .unavailable
                    guard completed > 0 else { throw failure }
                    return DiscoveryBatch(jobs: jobs, warning: failure.localizedDescription)
                }
            }
        }
        return DiscoveryBatch(jobs: jobs, warning: warning)
    }

    private func searchURL(role: String, page: Int) throws -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "himalayas.app"
        parts.path = "/jobs/api/search"
        var items = [
            URLQueryItem(name: "q", value: role),
            URLQueryItem(name: "sort", value: settings.order.rawValue),
            URLQueryItem(name: "page", value: String(page)),
        ]
        items.append(settings.country.isEmpty ? URLQueryItem(name: "worldwide", value: "true")
                                             : URLQueryItem(name: "country", value: settings.country))
        if !settings.seniority.isEmpty { items.append(URLQueryItem(name: "seniority", value: settings.seniority)) }
        parts.queryItems = items
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw HimalayasError.malformed }
        return url
    }
}
