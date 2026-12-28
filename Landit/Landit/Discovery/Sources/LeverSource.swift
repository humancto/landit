import Foundation

final class LeverSource: CompanyBoardSource, @unchecked Sendable {
    let name = "Lever"
    var isEnabled = true
    private let network: NetworkManager

    init(network: NetworkManager = .shared) {
        self.network = network
    }

    func slugs(in config: DiscoveryConfig) -> [String] {
        config.leverSlugs
    }

    func fetchBoard(slug: String, keywords: [String]) async throws -> [DiscoveredJob] {
        guard let url = URL(string: "https://api.lever.co/v0/postings/\(slug)?mode=json") else {
            throw URLError(.badURL)
        }
        let data = try await network.getData(url)
        guard let postings = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw NetworkError.invalidResponse }

        return postings.compactMap { posting -> DiscoveredJob? in
            guard let id = posting["id"] as? String,
                  let title = posting["text"] as? String else { return nil }

            let categories = posting["categories"] as? [String: Any]
            let location = categories?["location"] as? String
            let department = categories?["department"] as? String ?? ""

            let descriptionParts = posting["descriptionPlain"] as? String ?? ""

            // Keyword filter with typo tolerance — match title OR description.
            // Lever boards list ALL company jobs, so filtering is needed.
            let searchText = title + " " + descriptionParts
            guard QueryExpander.matchesAnyKeyword(searchText, keywords: keywords) else { return nil }
            let applyUrl = posting["hostedUrl"] as? String

            return DiscoveredJob(
                id: "lever_\(slug)_\(id)",
                title: title,
                company: slug,
                location: location,
                url: applyUrl,
                applyUrl: applyUrl,
                platform: "lever",
                description: String(descriptionParts.prefix(5000)),
                department: department,
                metadata: ["source": "lever", "slug": slug]
            )
        }
    }
}
