import Foundation

/// Native Indeed job scraper — no Python sidecar needed.
/// Uses Indeed's public search endpoint and parses the JSON embedded in the page.
final class IndeedSource: JobSource, @unchecked Sendable {
    let name = "Indeed"
    var isEnabled = true
    let allowsPipelineRetry = false
    private let session: URLSession

    init(session: URLSession? = nil) {
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "en-US,en;q=0.9",
        ]
        config.timeoutIntervalForRequest = 15
        self.session = session ?? URLSession(configuration: config)
    }

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        try await discoverWithDiagnostics(config: config).jobs
    }

    func discoverWithDiagnostics(config: DiscoveryConfig) async throws -> DiscoveryBatch {
        var jobs: [DiscoveredJob] = []
        for (index, query) in config.queries.prefix(3).enumerated() {
            try Task.checkCancellation()
            if index > 0 { try await Task.sleep(for: .milliseconds(500)) }
            guard let url = Self.searchURL(query: query, config: config) else { throw URLError(.badURL) }
            do {
                jobs += try await search(url: url, query: query)
            } catch {
                try Task.checkCancellation()
                guard !jobs.isEmpty else { throw error }
                return DiscoveryBatch(jobs: jobs, warning: "Indeed stopped responding. Earlier results are saved.")
            }
        }
        return DiscoveryBatch(jobs: jobs)
    }

    static func browserURL(for config: DiscoveryConfig) -> URL? {
        guard let query = config.queries.first else { return nil }
        return searchURL(query: query, config: config)
    }

    private static func searchURL(query: String, config: DiscoveryConfig) -> URL? {
        let location = config.remoteOnly ? "Remote" : config.locations.first {
            $0.lowercased() != "remote" && !$0.isEmpty
        } ?? config.locations.first ?? ""
        let radius = config.distanceMiles
        let limit = min(config.resultsPerQuery, 15) // Indeed shows ~15 per page

        var components = URLComponents(string: "https://www.indeed.com/jobs")!
        var queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "l", value: location),
            URLQueryItem(name: "radius", value: "\(radius)"),
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "fromage", value: "14"),
            URLQueryItem(name: "sort", value: "date"),
        ]
        if config.remoteOnly {
            queryItems.append(URLQueryItem(name: "remotejob", value: "032b3046-06a3-4876-8dfd-474eb5e7ed11"))
        }
        components.queryItems = queryItems
        // Preserve literal plus signs in roles like C++ in form-style query parsers.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    private func search(url: URL, query: String) async throws -> [DiscoveredJob] {

        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw NSError(domain: "IndeedSource", code: httpResponse.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Indeed declined this search (HTTP \(httpResponse.statusCode)). Try opening it in your browser."
            ])
        }
        guard let html = String(data: data, encoding: .utf8),
              !html.localizedCaseInsensitiveContains("<title>Just a moment"),
              !html.contains("/cdn-cgi/challenge-platform/") else {
            throw URLError(.cannotParseResponse)
        }
        return parseJobs(from: html, query: query)
    }

    private func parseJobs(from html: String, query: String) -> [DiscoveredJob] {
        var jobs: [DiscoveredJob] = []

        // Indeed embeds job data in window.mosaic.providerData or in data-jk attributes
        // Parse individual job cards using regex patterns on the HTML
        let jkPattern = #"data-jk="([a-f0-9]+)""#
        let titlePattern = #"<span[^>]*id="jobTitle[^"]*"[^>]*>([^<]+)</span>"#
        let titleAltPattern = #"jobTitle[^"]*"[^>]*>.*?<span[^>]*>([^<]+)</span>"#
        let companyPattern = #"data-testid="company-name"[^>]*>([^<]+)<"#
        let companyAltPattern = #"companyName[^"]*"[^>]*>([^<]+)<"#
        let locationPattern = #"data-testid="text-location"[^>]*>([^<]+)<"#
        let locationAltPattern = #"companyLocation[^"]*"[^>]*>([^<]+)<"#

        // Simpler approach: find all job keys and titles from the mosaic JSON data
        // Indeed puts JSON data in a script tag
        if let jsonRange = html.range(of: "window.mosaic.providerData[\"mosaic-provider-jobcards\"]="),
           let jsonStart = html.range(of: "{", range: jsonRange.upperBound..<html.endIndex) {
            // Find matching closing brace
            if let jsonData = extractJSON(from: html, startingAt: jsonStart.lowerBound) {
                let parsed = parseProviderJSON(jsonData)
                if !parsed.isEmpty { return parsed }
            }
        }

        // Fallback: regex parse the HTML for job card data
        let jkMatches = regexMatches(pattern: jkPattern, in: html)
        let titleMatches = regexMatches(pattern: titlePattern, in: html) + regexMatches(pattern: titleAltPattern, in: html)
        let companyMatches = regexMatches(pattern: companyPattern, in: html) + regexMatches(pattern: companyAltPattern, in: html)
        let locationMatches = regexMatches(pattern: locationPattern, in: html) + regexMatches(pattern: locationAltPattern, in: html)

        for (i, jk) in jkMatches.enumerated() {
            let title = i < titleMatches.count ? decodeHTMLEntities(titleMatches[i]) : "Untitled"
            let company = i < companyMatches.count ? decodeHTMLEntities(companyMatches[i]) : "Unknown"
            let location = i < locationMatches.count ? decodeHTMLEntities(locationMatches[i]) : nil

            guard title != "Untitled" else { continue }

            let jobUrl = "https://www.indeed.com/viewjob?jk=\(jk)"

            jobs.append(DiscoveredJob(
                id: "indeed_\(jk)",
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                company: company.trimmingCharacters(in: .whitespacesAndNewlines),
                location: location?.trimmingCharacters(in: .whitespacesAndNewlines),
                url: jobUrl,
                applyUrl: jobUrl,
                platform: "indeed",
                description: "",
                department: "",
                metadata: ["source": "indeed"]
            ))
        }

        return jobs
    }

    private func parseProviderJSON(_ data: Data) -> [DiscoveredJob] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let metaData = json["metaData"] as? [String: Any],
              let mosaicProviderJobCardsModel = metaData["mosaicProviderJobCardsModel"] as? [String: Any],
              let results = mosaicProviderJobCardsModel["results"] as? [[String: Any]] else {
            return []
        }

        return results.compactMap { result -> DiscoveredJob? in
            guard let jk = result["jobkey"] as? String,
                  let title = result["displayTitle"] as? String ?? result["title"] as? String,
                  !title.isEmpty else { return nil }

            let company = result["company"] as? String ?? "Unknown"
            let location = result["formattedLocation"] as? String ?? result["jobLocationCity"] as? String
            let snippet = result["snippet"] as? String ?? ""
            let dateStr = result["formattedRelativeDate"] as? String

            let jobUrl = "https://www.indeed.com/viewjob?jk=\(jk)"

            return DiscoveredJob(
                id: "indeed_\(jk)",
                title: decodeHTMLEntities(title).trimmingCharacters(in: .whitespacesAndNewlines),
                company: decodeHTMLEntities(company).trimmingCharacters(in: .whitespacesAndNewlines),
                location: location,
                url: jobUrl,
                applyUrl: jobUrl,
                platform: "indeed",
                description: decodeHTMLEntities(snippet),
                department: "",
                metadata: ["source": "indeed"],
                datePosted: dateStr
            )
        }
    }

    private func extractJSON(from html: String, startingAt: String.Index) -> Data? {
        var depth = 0
        var i = startingAt
        let start = startingAt
        while i < html.endIndex {
            let c = html[i]
            if c == "{" { depth += 1 }
            else if c == "}" { depth -= 1; if depth == 0 {
                let jsonStr = String(html[start...i])
                return jsonStr.data(using: .utf8)
            }}
            i = html.index(after: i)
        }
        return nil
    }

    private func regexMatches(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges >= 2,
                  let captureRange = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[captureRange])
        }
    }

    private func decodeHTMLEntities(_ str: String) -> String {
        HTMLCleaner.strip(str)
    }
}
