import Foundation
import CryptoKit

struct HimalayasPage: Decodable {
    struct Row: Decodable {
        let value: HimalayasListing?
        init(from decoder: Decoder) { value = try? HimalayasListing(from: decoder) }
    }
    let jobs: [Row]
}

struct HimalayasListing: Decodable {
    let guid: String
    let applicationLink: String
    let expiryDate: Double
    let title: String
    let companyName: String
    let locationRestrictions: [String]?
    let timezoneRestrictions: [Double]?
    let seniority: [String]?
    let employmentType: String?
    let excerpt: String?
    let description: String?
    let minSalary: Double?
    let maxSalary: Double?
    let currency: String?
    let salaryPeriod: String?
    let pubDate: Double?

    static func canonical(_ guid: String) -> URL? {
        guard guid.range(of: #"^https://himalayas\.app/companies/[a-zA-Z0-9_-]+/jobs/[a-zA-Z0-9_-]+$"#,
                         options: .regularExpression) != nil else { return nil }
        return URL(string: guid)
    }

    // Keep the exact URL, including provider attribution, rather than
    // rebuilding it from query items or resolving an employer redirect.
    var applyURL: URL? {
        guard Self.canonical(guid) != nil,
              applicationLink == guid || applicationLink.hasPrefix(guid + "?"),
              let url = URL(string: applicationLink), url.absoluteString == applicationLink,
              url.fragment == nil else { return nil }
        return url
    }

    private var pay: String? {
        guard let currency, currency.count == 3, currency.allSatisfy(\.isLetter),
              let period = salaryPeriod, ["annual", "monthly", "fortnightly", "weekly", "hourly"].contains(period)
        else { return nil }
        func amount(_ value: Double?) -> String? {
            guard let value, value > 0, value <= 1_000_000_000 else { return nil }
            return value.formatted(.number.precision(.fractionLength(0...2)))
        }
        let range: String
        switch (amount(minSalary), amount(maxSalary)) {
        case let (low?, high?): range = low == high ? low : "\(low)–\(high)"
        case let (low?, nil): range = "\(low)+"
        case let (nil, high?): range = "Up to \(high)"
        default: return nil
        }
        return "\(currency.uppercased()) \(range) · \(period)"
    }

    func job(country: String, now: Date = Date()) -> DiscoveredJob? {
        guard expiryDate > now.timeIntervalSince1970, expiryDate < 253402300800, applyURL != nil else { return nil }
        let role = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let company = companyName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !role.isEmpty, !company.isEmpty else { return nil }
        let places = locationRestrictions ?? []
        let name = Locale(identifier: "en_US").localizedString(forRegionCode: country) ?? country
        if !places.isEmpty {
            guard !country.isEmpty, places.contains(where: {
                $0.caseInsensitiveCompare(country) == .orderedSame || $0.caseInsensitiveCompare(name) == .orderedSame
            }) else { return nil }
        }
        var facts = ["remote": "true", "expires": String(expiryDate)]
        facts["pay"] = pay
        facts["type"] = employmentType
        facts["level"] = seniority?.joined(separator: ", ")
        facts["updated"] = pubDate.map { String($0) }
        if let zones = timezoneRestrictions, !zones.isEmpty, zones.count < 30 {
            facts["zones"] = zones.sorted().map { "UTC\($0 >= 0 ? "+" : "")\($0.formatted())" }
                .joined(separator: ", ")
        }
        if !places.isEmpty {
            facts["countries"] = places.count <= 6 ? places.joined(separator: ", ") : "\(name) and \(places.count - 1) other countries"
        }
        let summary = description?.isEmpty == false ? description : excerpt
        let digest = SHA256.hash(data: Data(guid.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        var job = DiscoveredJob(
            id: "himalayas_" + digest, title: role, company: company,
            location: places.isEmpty ? "Remote · Worldwide" : "Remote · \(name)",
            url: guid, applyUrl: applicationLink, platform: "himalayas",
            description: HTMLCleaner.strip(String((summary ?? "").prefix(16000))),
            department: "", metadata: facts
        )
        // Only comparable annual USD amounts belong in Landit's salary sort.
        if currency == "USD", salaryPeriod == "annual" {
            func annual(_ amount: Double?) -> Int? {
                guard let amount, (1...1_000_000_000).contains(amount) else { return nil }
                return Int(amount.rounded())
            }
            job.salaryMin = annual(minSalary)
            job.salaryMax = annual(maxSalary)
        }
        return job
    }
}

extension Application {
    var isHimalayas: Bool { platform == "himalayas" }

    var himalayasDetails: [String: String] {
        guard isHimalayas else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: Data(metadata.utf8))) ?? [:]
    }

    func isClosedHimalayas(at date: Date = Date()) -> Bool {
        isHimalayas && (himalayasDetails["expires"].flatMap(Double.init) ?? 0) <= date.timeIntervalSince1970
    }
}
