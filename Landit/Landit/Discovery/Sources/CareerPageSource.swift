import Foundation
import SwiftSoup
import os

final class CareerPageSource: JobSource, @unchecked Sendable {
    let name = "Career Pages"
    var isEnabled = true
    private let network: NetworkManager
    private let logger = Logger(subsystem: "com.landit.app", category: "CareerPage")

    init(network: NetworkManager = .shared) {
        self.network = network
    }

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        var allJobs: [DiscoveredJob] = []
        var lastError: Error?
        var attempted = 0

        for pageURL in config.customCareerPages {
            guard let url = URL(string: pageURL) else {
                logger.warning("Skipping malformed career page URL")
                continue
            }
            attempted += 1
            do {
                let jobs = try await scrape(url: url, keywords: config.roleKeywords)
                allJobs.append(contentsOf: jobs)
            } catch {
                // Per-page errors are logged but don't abort the whole run —
                // one broken site shouldn't nuke a multi-page config.
                logger.warning("Career page scrape failed (code \((error as NSError).code))")
                lastError = error
            }
        }

        // Only propagate an error if EVERY page failed and nothing came back.
        // Otherwise the pipeline would mark us failed even when partial data arrived.
        if allJobs.isEmpty, attempted > 0, let lastError {
            throw lastError
        }
        return allJobs
    }

    private func scrape(url: URL, keywords: [String]) async throws -> [DiscoveredJob] {
        let data = try await network.getData(url)
        guard let html = String(data: data, encoding: .utf8) else { return [] }

        let doc = try SwiftSoup.parse(html)
        let host = url.host ?? "unknown"

        // Look for common career page patterns
        var jobs: [DiscoveredJob] = []

        // Try common selectors for job listings
        let selectors = [
            "a[href*='job'], a[href*='career'], a[href*='position'], a[href*='opening']",
            ".job-listing a, .career-listing a, .opening a",
            "[class*='job'] a, [class*='position'] a, [class*='opening'] a",
        ]

        for selector in selectors {
            guard let links = try? doc.select(selector) else { continue }
            for link in links.array() {
                guard let title = try? link.text(),
                      !title.isEmpty,
                      title.count > 3 else { continue }

                let matchesKeyword = keywords.isEmpty || keywords.contains { title.lowercased().contains($0.lowercased()) }
                guard matchesKeyword else { continue }

                let href = (try? link.attr("href")) ?? ""
                let jobUrl: String
                if href.hasPrefix("http") {
                    jobUrl = href
                } else {
                    jobUrl = "\(url.scheme ?? "https")://\(url.host ?? "")\(href)"
                }

                let id = "career_\(host)_\(href.hashValue)"

                jobs.append(DiscoveredJob(
                    id: id,
                    title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                    company: host,
                    location: nil,
                    url: jobUrl,
                    applyUrl: jobUrl,
                    platform: "career_page",
                    description: "",
                    department: "",
                    metadata: ["source": "career_page", "pageUrl": url.absoluteString]
                ))
            }
            if !jobs.isEmpty { break } // Use first selector that works
        }

        return jobs
    }
}
