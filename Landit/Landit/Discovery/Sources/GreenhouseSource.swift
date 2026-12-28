import Foundation

final class GreenhouseSource: CompanyBoardSource, @unchecked Sendable {
    let name = "Greenhouse"
    var isEnabled = true
    private let network: NetworkManager

    init(network: NetworkManager = .shared) {
        self.network = network
    }

    func slugs(in config: DiscoveryConfig) -> [String] {
        config.greenhouseSlugs
    }

    func fetchBoard(slug: String, keywords: [String]) async throws -> [DiscoveredJob] {
        guard let url = URL(string: "https://boards-api.greenhouse.io/v1/boards/\(slug)/jobs?content=true") else {
            throw URLError(.badURL)
        }
        let data = try await network.getData(url)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let jobsArray = json?["jobs"] as? [[String: Any]] else { throw NetworkError.invalidResponse }

        return jobsArray.compactMap { job -> DiscoveredJob? in
            guard let id = job["id"] as? Int,
                  let title = job["title"] as? String else { return nil }

            let location = (job["location"] as? [String: Any])?["name"] as? String
            let content = job["content"] as? String ?? ""
            let description = stripHTML(content)

            // Keyword filter with typo tolerance — match title OR description.
            // Greenhouse boards list ALL company jobs, so filtering is needed.
            let searchText = title + " " + description
            guard QueryExpander.matchesAnyKeyword(searchText, keywords: keywords) else { return nil }

            let departments = job["departments"] as? [[String: Any]]
            let department = (departments?.first?["name"] as? String) ?? ""

            let applyUrl = (job["absolute_url"] as? String)

            return DiscoveredJob(
                id: "greenhouse_\(slug)_\(id)",
                title: title,
                company: slug,
                location: location,
                url: applyUrl,
                applyUrl: applyUrl,
                platform: "greenhouse",
                description: String(description.prefix(5000)),
                department: department,
                metadata: ["source": "greenhouse", "slug": slug]
            )
        }
    }

    private func stripHTML(_ html: String) -> String {
        HTMLCleaner.strip(html)
    }
}
