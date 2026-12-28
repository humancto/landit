import Foundation

final class AdzunaSource: JobSource, @unchecked Sendable {
    let name = "Adzuna"
    var isEnabled = true
    private let network: NetworkManager
    private let appId: String
    private let appKey: String

    init(appId: String, appKey: String, network: NetworkManager = .shared) {
        self.appId = appId
        self.appKey = appKey
        self.network = network
    }

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        var allJobs: [DiscoveredJob] = []

        for query in config.queries {
            for location in config.locations {
                let jobs = try await search(query: query, location: location, config: config)
                allJobs.append(contentsOf: jobs)
            }
        }

        return allJobs
    }

    private func search(query: String, location: String, config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        var components = URLComponents(string: "https://api.adzuna.com/v1/api/jobs/us/search/1")!
        components.queryItems = [
            URLQueryItem(name: "app_id", value: appId),
            URLQueryItem(name: "app_key", value: appKey),
            URLQueryItem(name: "results_per_page", value: "\(config.resultsPerQuery)"),
            URLQueryItem(name: "what", value: query),
            URLQueryItem(name: "where", value: location),
        ]
        guard let url = components.url else { return [] }

        let data = try await network.getCredentialedData(url)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let results = json?["results"] as? [[String: Any]] else { return [] }

        return results.compactMap { result -> DiscoveredJob? in
            guard let id = result["id"] as? String ?? (result["id"] as? Int).map(String.init),
                  let title = result["title"] as? String else { return nil }

            let company = (result["company"] as? [String: Any])?["display_name"] as? String ?? "Unknown"
            let resultLocation = (result["location"] as? [String: Any])?["display_name"] as? String
            let description = result["description"] as? String ?? ""
            let redirectUrl = result["redirect_url"] as? String
            let salaryMin = result["salary_min"] as? Int
            let salaryMax = result["salary_max"] as? Int
            let created = result["created"] as? String

            return DiscoveredJob(
                id: "adzuna_\(id)",
                title: title,
                company: company,
                location: resultLocation,
                url: redirectUrl,
                applyUrl: redirectUrl,
                platform: "adzuna",
                description: String(description.prefix(5000)),
                department: "",
                metadata: ["source": "adzuna"],
                datePosted: created,
                salaryMin: salaryMin,
                salaryMax: salaryMax
            )
        }
    }
}
