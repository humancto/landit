import Foundation

final class AshbySource: CompanyBoardSource, @unchecked Sendable {
    let name = "Ashby"
    var isEnabled = true
    private let network: NetworkManager

    init(network: NetworkManager = .shared) {
        self.network = network
    }

    func slugs(in config: DiscoveryConfig) -> [String] {
        config.ashbySlugs
    }

    func fetchBoard(slug: String, keywords: [String]) async throws -> [DiscoveredJob] {
        guard let url = URL(string: "https://api.ashbyhq.com/posting-api/job-board/\(slug)") else {
            throw URLError(.badURL)
        }
        let data = try await network.getData(url)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let jobsArray = json?["jobs"] as? [[String: Any]] else { throw NetworkError.invalidResponse }

        return jobsArray.compactMap { job -> DiscoveredJob? in
            guard let id = job["id"] as? String,
                  let title = job["title"] as? String else { return nil }

            let location = job["location"] as? String
            let description = job["descriptionPlain"] as? String
                ?? stripHTML(job["descriptionHtml"] as? String ?? "")
            let department = job["department"] as? String ?? ""

            // Keyword filter — Ashby boards list ALL company jobs
            let searchText = title + " " + description
            guard QueryExpander.matchesAnyKeyword(searchText, keywords: keywords) else { return nil }

            let applyUrl = job["jobUrl"] as? String
                ?? job["applyUrl"] as? String

            return DiscoveredJob(
                id: "ashby_\(slug)_\(id)",
                title: title,
                company: slug,
                location: location,
                url: applyUrl,
                applyUrl: applyUrl,
                platform: "ashby",
                description: String(description.prefix(5000)),
                department: department,
                metadata: ["source": "ashby", "slug": slug]
            )
        }
    }

    private func stripHTML(_ html: String) -> String {
        HTMLCleaner.strip(html)
    }
}
