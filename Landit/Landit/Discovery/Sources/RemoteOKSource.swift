import Foundation

final class RemoteOKSource: JobSource, @unchecked Sendable {
    let name = "RemoteOK"
    var isEnabled = true
    private let network: NetworkManager

    init(network: NetworkManager = .shared) {
        self.network = network
    }

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        let url = URL(string: "https://remoteok.com/api")!
        let data = try await network.getData(url)
        guard let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }

        // First item is metadata, skip it
        let jobs = items.dropFirst()

        return jobs.compactMap { item -> DiscoveredJob? in
            guard let id = item["id"] as? String ?? (item["id"] as? Int).map(String.init),
                  let title = item["position"] as? String,
                  let company = item["company"] as? String else { return nil }

            let description = item["description"] as? String ?? ""

            // Keyword filter with typo tolerance
            let searchText = title + " " + description
            guard QueryExpander.matchesAnyKeyword(searchText, keywords: config.roleKeywords) else { return nil }
            let jobUrl = item["url"] as? String
            let location = item["location"] as? String ?? "Remote"
            let tags = item["tags"] as? [String] ?? []
            let datePosted = item["date"] as? String
            let salaryMin = (item["salary_min"] as? Double).map(Int.init) ?? (item["salary_min"] as? Int)
            let salaryMax = (item["salary_max"] as? Double).map(Int.init) ?? (item["salary_max"] as? Int)

            return DiscoveredJob(
                id: "remoteok_\(id)",
                title: title,
                company: company,
                location: location,
                url: jobUrl.map { "https://remoteok.com\($0)" },
                applyUrl: item["apply_url"] as? String,
                platform: "remoteok",
                description: String(description.prefix(5000)),
                department: "",
                metadata: ["source": "remoteok", "tags": tags.joined(separator: ",")],
                datePosted: datePosted,
                salaryMin: salaryMin,
                salaryMax: salaryMax
            )
        }
    }
}
