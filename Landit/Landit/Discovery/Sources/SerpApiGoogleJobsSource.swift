import Foundation
import os

/// Google Jobs scraper via SerpAPI (BYOK). User provides their own API key
/// so they own the quota, we just enforce safety rails around it.
///
/// **Call accounting:** ONE SerpAPI call per Discovery run, period. No
/// `queries × locations` fan-out like Adzuna. We take the first query +
/// first location the user configured and make one request. Rationale:
/// the free tier is 250 calls/month and users run Discovery multiple times
/// a day — if we fanned out, a 3-query × 2-location config would burn 6
/// credits per run and exhaust the month in 40 runs. One call per run
/// keeps accounting predictable: "1 Discovery run = 1 SerpAPI credit."
///
/// **Safety rails enforced via `SerpApiUsageTracker`:**
/// - Monthly cap: 240 (10-call buffer under the 250 ceiling)
/// - Daily cap: 15
/// - Cooldown: 30s between calls
/// - No pagination (page 1 only — nobody goes past page 1)
/// - No auto-retry on failure (each retry = another paid credit)
/// - No background scheduler calls (manual Discovery runs only; enforced
///   by `BackgroundScheduler` simply not registering this source)
///
/// Google Jobs aggregates LinkedIn, Indeed, ZipRecruiter, Glassdoor, and
/// direct company career pages in a single response — so one credit gets
/// you roughly the same coverage as running 4+ scrapers in parallel.
final class SerpApiGoogleJobsSource: JobSource, @unchecked Sendable {
    let name = "Google Jobs (SerpAPI)"
    var isEnabled = true

    private let apiKey: String
    private let network: NetworkManager
    private let tracker: SerpApiUsageTracker
    private let logger = Logger(subsystem: "com.landit.app", category: "SerpApi.GoogleJobs")

    init(apiKey: String, network: NetworkManager = .shared, tracker: SerpApiUsageTracker = .shared) {
        self.apiKey = apiKey
        self.network = network
        self.tracker = tracker
    }

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        // Take first query + first location only. Callers that want more
        // coverage must run Discovery multiple times — each run is 1 credit.
        guard let query = config.queries.first, !query.isEmpty else {
            logger.info("No query configured, skipping SerpAPI run")
            return []
        }
        let location = config.locations.first ?? "United States"

        // Pre-flight: throws BlockReason if any cap is violated. Let the
        // error bubble up — the pipeline catches it and shows it as a
        // per-source failure, which is exactly what we want the user to see.
        try await tracker.canCall()

        var components = URLComponents(string: "https://serpapi.com/search.json")!
        components.queryItems = [
            URLQueryItem(name: "engine", value: "google_jobs"),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "location", value: location),
            URLQueryItem(name: "google_domain", value: "google.com"),
            URLQueryItem(name: "hl", value: "en"),
            URLQueryItem(name: "gl", value: "us"),
            URLQueryItem(name: "api_key", value: apiKey),
        ]
        guard let url = components.url else {
            logger.error("Failed to build SerpAPI URL")
            return []
        }

        // Record the call BEFORE the HTTP request — SerpAPI charges per
        // request hit on their servers, not per successful response. If
        // we only recorded on success the user could burn through their
        // quota via a network flap that never decrements our local counter.
        // Use `.none` retry policy so the NetworkManager doesn't silently
        // re-fire the request (which would double-charge the user).
        await tracker.recordCall()

        let data = try await network.getCredentialedData(url, policy: .none)

        return parse(data: data, query: query, location: location)
    }

    // MARK: - Parsing

    private func parse(data: Data, query: String, location: String) -> [DiscoveredJob] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            logger.error("SerpAPI response was not JSON")
            return []
        }

        // SerpAPI surfaces errors in an "error" top-level key instead of HTTP
        // status codes. Log it loudly so the user sees why their quota was
        // spent on nothing.
        if root["error"] != nil {
            logger.error("SerpAPI rejected the search request")
            return []
        }

        guard let results = root["jobs_results"] as? [[String: Any]] else {
            logger.info("SerpAPI returned no jobs_results")
            return []
        }

        return results.compactMap { job -> DiscoveredJob? in
            guard let title = job["title"] as? String,
                  let company = job["company_name"] as? String else {
                return nil
            }

            let jobLocation = job["location"] as? String
            let via = job["via"] as? String ?? ""
            let description = job["description"] as? String ?? ""
            let jobId = job["job_id"] as? String ?? UUID().uuidString

            // Prefer apply_options[0].link (usually the real source URL —
            // Greenhouse, Lever, LinkedIn, etc.) over share_link (which
            // always points at Google's own job search page).
            let applyOptions = job["apply_options"] as? [[String: Any]] ?? []
            let applyLink = applyOptions.first?["link"] as? String
            let shareLink = job["share_link"] as? String
            let resolvedUrl = applyLink ?? shareLink

            // Pull structured extensions (schedule, salary, posted_at) if
            // SerpAPI parsed them out of the raw extensions strings.
            let detected = job["detected_extensions"] as? [String: Any] ?? [:]
            let postedAt = detected["posted_at"] as? String
            let schedule = detected["schedule_type"] as? String
            let salary = detected["salary"] as? String

            // Best-effort salary parsing from the detected string (e.g.
            // "$120K–$150K a year"). Too brittle to be worth a full parser —
            // leave min/max nil if we can't confidently extract both.
            let (salaryMin, salaryMax) = Self.parseSalaryRange(salary)

            var metadata: [String: String] = [
                "source": "serpapi_google_jobs",
                "via": via,
            ]
            if let schedule { metadata["schedule"] = schedule }
            if let salary { metadata["salary_raw"] = salary }

            // Truncate description to keep DB rows sane — SerpAPI can return
            // 5–10KB of description per job and we don't need all of it for
            // scoring/dedup.
            let truncated = String(description.prefix(5000))

            return DiscoveredJob(
                id: "serpapi_\(jobId)",
                title: title,
                company: company,
                location: jobLocation,
                url: resolvedUrl,
                applyUrl: resolvedUrl,
                platform: "google_jobs",
                description: truncated,
                department: "",
                metadata: metadata,
                datePosted: postedAt,
                salaryMin: salaryMin,
                salaryMax: salaryMax
            )
        }
    }

    /// Parse a SerpAPI salary string like "$120K–$150K a year" into (min, max).
    /// Returns (nil, nil) unless both ends are found — partial parses are
    /// worse than no data because they'd skew salary filters.
    static func parseSalaryRange(_ raw: String?) -> (Int?, Int?) {
        guard let raw, !raw.isEmpty else { return (nil, nil) }

        // Find all numbers with optional K/M suffix
        let pattern = #"\$?([\d,]+(?:\.\d+)?)\s*([KkMm])?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return (nil, nil)
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))

        let numbers: [Int] = matches.compactMap { match -> Int? in
            guard match.numberOfRanges >= 2 else { return nil }
            let numStr = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
            guard let base = Double(numStr) else { return nil }
            let suffix: String
            if match.numberOfRanges >= 3, match.range(at: 2).location != NSNotFound {
                suffix = ns.substring(with: match.range(at: 2)).lowercased()
            } else {
                suffix = ""
            }
            let multiplier: Double = suffix == "k" ? 1_000 : (suffix == "m" ? 1_000_000 : 1)
            return Int(base * multiplier)
        }

        guard numbers.count >= 2 else {
            // Single number — could be either a min (salary from) or a flat
            // rate. Don't guess.
            return (nil, nil)
        }
        return (numbers[0], numbers[1])
    }
}
