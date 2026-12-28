import Foundation
import CryptoKit

/// Native LinkedIn job scraper — no Python sidecar needed.
/// Uses LinkedIn's public job search API (no auth required for public listings).
final class LinkedInSource: JobSource, @unchecked Sendable {
    let name = "LinkedIn"
    var isEnabled = true
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "en-US,en;q=0.9",
        ]
        config.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: config)
    }

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        var allJobs: [DiscoveredJob] = []

        for query in config.queries.prefix(3) {
            let location = config.locations.first ?? ""
            let jobs = try await search(query: query, location: location, config: config)
            allJobs.append(contentsOf: jobs)
            if config.queries.count > 1 { try? await Task.sleep(for: .milliseconds(800)) }
        }

        return allJobs
    }

    private func search(query: String, location: String, config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        let count = min(config.resultsPerQuery, 25)

        var components = URLComponents(string: "https://www.linkedin.com/jobs-guest/jobs/api/seeMoreJobPostings/search")!
        var queryItems = [
            URLQueryItem(name: "keywords", value: query),
            URLQueryItem(name: "location", value: location),
            URLQueryItem(name: "start", value: "0"),
            URLQueryItem(name: "count", value: "\(count)"),
            URLQueryItem(name: "sortBy", value: "DD"),
            URLQueryItem(name: "f_TPR", value: "r604800"), // past week
        ]
        if config.remoteOnly {
            queryItems.append(URLQueryItem(name: "f_WT", value: "2"))
        }
        components.queryItems = queryItems
        guard let url = components.url else { return [] }

        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode),
              let html = String(data: data, encoding: .utf8) else { return [] }

        return parseJobs(from: html)
    }

    private func parseJobs(from html: String) -> [DiscoveredJob] {
        var jobs: [DiscoveredJob] = []

        // LinkedIn returns HTML fragments with job cards
        // Each card is in a <li> with base-card class
        let cardChunks = html.components(separatedBy: "base-card relative")

        for chunk in cardChunks.dropFirst() { // skip first empty split
            let title = extractText(pattern: #"base-search-card__title[^>]*>([^<]+)<"#, from: chunk)
                ?? extractText(pattern: #"sr-only">([^<]+)</span>"#, from: chunk)
            // Company name sits inside a nested <a class="hidden-nested-link"> —
            // the subtitle div itself only has whitespace, so that regex returns
            // an empty string (not nil), defeating the `??` fallback. Prefer the
            // nested link, fall through to subtitle only if it's missing.
            let company = extractText(pattern: #"hidden-nested-link[^>]*>([^<]+)<"#, from: chunk)
                ?? extractText(pattern: #"base-search-card__subtitle[^>]*>([^<]+)<"#, from: chunk)
            let location = extractText(pattern: #"job-search-card__location[^>]*>([^<]+)<"#, from: chunk)
            let jobUrl = extractAttribute(pattern: #"href="(https://www\.linkedin\.com/jobs/view/[^"?]+)"#, from: chunk)
            let datePosted = extractAttribute(pattern: #"datetime="([^"]+)"#, from: chunk)

            guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let company = company?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }

            // Extract job ID from URL. Fall back to a deterministic hash of
            // title+company — NOT `hashValue`, which is per-process random and
            // would let the same job look "new" on every run (same bug we
            // already fixed in JobSpySource).
            let jobId: String
            if let url = jobUrl, let idMatch = url.split(separator: "/").last.map(String.init) {
                jobId = "linkedin_\(idMatch)"
            } else {
                let digest = SHA256.hash(data: Data("\(title)|\(company)".utf8))
                let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
                jobId = "linkedin_\(hex)"
            }

            jobs.append(DiscoveredJob(
                id: jobId,
                title: decodeHTMLEntities(title),
                company: decodeHTMLEntities(company),
                location: location?.trimmingCharacters(in: .whitespacesAndNewlines),
                url: jobUrl,
                applyUrl: jobUrl,
                platform: "linkedin",
                description: "",
                department: "",
                metadata: ["source": "linkedin"],
                datePosted: datePosted
            ))
        }

        return jobs
    }

    private func extractText(pattern: String, from text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let captureRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[captureRange])
    }

    private func extractAttribute(pattern: String, from text: String) -> String? {
        extractText(pattern: pattern, from: text)
    }

    private func decodeHTMLEntities(_ str: String) -> String {
        HTMLCleaner.decodeEntities(str)
    }
}
