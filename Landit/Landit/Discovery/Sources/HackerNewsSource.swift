import Foundation

final class HackerNewsSource: JobSource, @unchecked Sendable {
    let name = "HN Who is Hiring"
    var isEnabled = true
    private let network: NetworkManager

    init(network: NetworkManager = .shared) {
        self.network = network
    }

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        // Find the latest monthly "Ask HN: Who is hiring?" thread.
        // Restrict to whoishiring@ posts so we don't accidentally pick up
        // "Tell HN / Show HN" discussions that also contain that phrase.
        // Algolia tags: author_whoishiring,story finds the canonical monthly thread.
        let searchURL = URL(string: "https://hn.algolia.com/api/v1/search_by_date?tags=story,author_whoishiring&query=%22Ask+HN%3A+Who+is+hiring%22&hitsPerPage=1")!
        let searchData = try await network.getData(searchURL)
        let searchJSON = try JSONSerialization.jsonObject(with: searchData) as? [String: Any]
        guard let hits = searchJSON?["hits"] as? [[String: Any]],
              let storyId = hits.first?["objectID"] as? String else { return [] }

        // Fetch comments
        let commentsURL = URL(string: "https://hn.algolia.com/api/v1/items/\(storyId)")!
        let commentsData = try await network.getData(commentsURL)
        let commentsJSON = try JSONSerialization.jsonObject(with: commentsData) as? [String: Any]
        guard let children = commentsJSON?["children"] as? [[String: Any]] else { return [] }

        return children.compactMap { comment -> DiscoveredJob? in
            guard let id = comment["id"] as? Int,
                  let text = comment["text"] as? String,
                  !text.isEmpty else { return nil }

            // Extract company from first line (convention: "Company Name | ...")
            let lines = text.components(separatedBy: "<p>")
            guard let firstLine = lines.first else { return nil }
            let cleanFirst = stripHTML(firstLine)

            let parts = cleanFirst.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let company = parts.first, !company.isEmpty else { return nil }

            let title = parts.count > 1 ? parts[1] : "Various Roles"
            let location = parts.count > 2 ? parts[2] : nil

            let description = stripHTML(text)

            // Keyword filter with typo tolerance
            let searchText = cleanFirst + " " + description
            guard QueryExpander.matchesAnyKeyword(searchText, keywords: config.roleKeywords) else { return nil }

            return DiscoveredJob(
                id: "hn_\(id)",
                title: title,
                company: company,
                location: location,
                url: "https://news.ycombinator.com/item?id=\(id)",
                applyUrl: nil,
                platform: "hackernews",
                description: String(description.prefix(5000)),
                department: "",
                metadata: ["source": "hackernews", "storyId": storyId]
            )
        }
    }

    private func stripHTML(_ html: String) -> String {
        HTMLCleaner.strip(html)
    }
}
