import Foundation

enum ContextGraphExporter {

    /// Compact natural language summary optimized for LLM context windows.
    /// Designed to be token-efficient — an LLM can understand the user's full
    /// career picture from this alone, without searching any files.
    static func naturalLanguage(from graph: ContextGraph) -> String {
        let user = graph.nodes.first { $0.type == .user }
        let companies = graph.nodes.filter { $0.type == .company }
        let apps = graph.nodes.filter { $0.type == .application }
        let skills = graph.nodes.filter { $0.type == .skill }
        let contacts = graph.nodes.filter { $0.type == .contact }
        let interviews = graph.nodes.filter { $0.type == .interview }
        let offers = graph.nodes.filter { $0.type == .offer }
        let roles = graph.nodes.filter { $0.type == .role }

        var lines: [String] = []

        // Identity
        let name = user?.label ?? "User"
        let role = user?.metadata["role"] ?? ""
        let exp = user?.metadata["experience"] ?? ""
        let loc = user?.metadata["location"] ?? ""
        lines.append("# \(name)")
        if !role.isEmpty || !exp.isEmpty {
            lines.append("\(role)\(!exp.isEmpty ? " (\(exp))" : "")\(!loc.isEmpty ? " | \(loc)" : "")")
        }

        // Target roles
        if !roles.isEmpty {
            lines.append("\nTarget: \(roles.map(\.label).joined(separator: ", "))")
        }

        // Skills
        if !skills.isEmpty {
            let primary = skills.filter { $0.metadata["type"] == "primary" }.map(\.label)
            let secondary = skills.filter { $0.metadata["type"] == "secondary" }.map(\.label)
            if !primary.isEmpty { lines.append("Skills: \(primary.joined(separator: ", "))") }
            if !secondary.isEmpty { lines.append("Also: \(secondary.joined(separator: ", "))") }
        }

        // Pipeline summary
        lines.append("\n## Pipeline")
        let statusCounts = Dictionary(grouping: apps, by: { $0.metadata["status"] ?? "?" })
            .mapValues(\.count)
            .sorted { $0.value > $1.value }
        for (status, count) in statusCounts {
            lines.append("- \(status): \(count)")
        }
        lines.append("- Companies: \(companies.count)")

        // Top matches (score > 0)
        let scored = apps.filter { Int($0.metadata["score"] ?? "") ?? 0 > 0 }
            .sorted { Int($0.metadata["score"] ?? "0") ?? 0 > Int($1.metadata["score"] ?? "0") ?? 0 }
        if !scored.isEmpty {
            lines.append("\n## Top Matches")
            for app in scored.prefix(10) {
                let score = app.metadata["score"] ?? "?"
                let company = app.metadata["company"] ?? "?"
                lines.append("- \(app.label) @ \(company) (score: \(score))")
            }
        }

        // Network
        if !contacts.isEmpty {
            lines.append("\n## Network (\(contacts.count) contacts)")
            let byCompany = Dictionary(grouping: contacts) { $0.metadata["company"] ?? "" }
                .filter { !$0.key.isEmpty }
                .sorted { $0.value.count > $1.value.count }
            for (company, people) in byCompany.prefix(10) {
                let names = people.map(\.label).joined(separator: ", ")
                lines.append("- \(company): \(names)")
            }
            let unaffiliated = contacts.filter { ($0.metadata["company"] ?? "").isEmpty }
            if !unaffiliated.isEmpty {
                lines.append("- Unaffiliated: \(unaffiliated.map(\.label).joined(separator: ", "))")
            }
        }

        // Interviews
        if !interviews.isEmpty {
            let scores = interviews.compactMap { Int($0.metadata["score"] ?? "") }
            let avg = scores.isEmpty ? 0 : scores.reduce(0, +) / scores.count
            lines.append("\n## Interviews: \(interviews.count) sessions, avg score \(avg)")
        }

        // Offers
        if !offers.isEmpty {
            lines.append("\n## Offers")
            for offer in offers {
                let salary = offer.metadata["salary"] ?? "?"
                let status = offer.metadata["status"] ?? "?"
                lines.append("- \(salary) (\(status))")
            }
        }

        // Relationships summary (compact)
        let edgeTypeCounts = Dictionary(grouping: graph.edges, by: \.relationship)
            .mapValues(\.count)
        lines.append("\n## Graph: \(graph.nodeCount) nodes, \(graph.edgeCount) edges")
        for (rel, count) in edgeTypeCounts.sorted(by: { $0.value > $1.value }) {
            lines.append("- \(rel.rawValue): \(count)")
        }

        return lines.joined(separator: "\n")
    }

    /// Structured JSON for programmatic consumption / tool use.
    static func json(from graph: ContextGraph) -> String {
        let user = graph.nodes.first { $0.type == .user }

        struct Export: Codable {
            let user: UserExport
            let targetRoles: [String]
            let skills: [String]
            let pipeline: [AppExport]
            let companies: [CompanyExport]
            let contacts: [ContactExport]
            let interviews: [InterviewExport]
            let offers: [OfferExport]
            let stats: StatsExport
        }

        struct UserExport: Codable {
            let name, role, experience, location: String
        }

        struct AppExport: Codable {
            let title, company, status: String
            let score: String
        }

        struct CompanyExport: Codable {
            let name: String
            let applicationCount: Int
            let contactCount: Int
        }

        struct ContactExport: Codable {
            let name, company, role, status: String
        }

        struct InterviewExport: Codable {
            let type, difficulty, score: String
        }

        struct OfferExport: Codable {
            let salary, status, equity: String
        }

        struct StatsExport: Codable {
            let nodes, edges, companies, applications, contacts, interviews, offers: Int
        }

        let apps = graph.nodes.filter { $0.type == .application }
        let companies = graph.nodes.filter { $0.type == .company }
        let contacts = graph.nodes.filter { $0.type == .contact }

        // Count applications per company
        var appCountByCompany: [String: Int] = [:]
        for app in apps {
            let key = (app.metadata["company"] ?? "").lowercased()
            appCountByCompany[key, default: 0] += 1
        }
        var contactCountByCompany: [String: Int] = [:]
        for c in contacts {
            let key = (c.metadata["company"] ?? "").lowercased()
            if !key.isEmpty { contactCountByCompany[key, default: 0] += 1 }
        }

        let export = Export(
            user: UserExport(
                name: user?.label ?? "",
                role: user?.metadata["role"] ?? "",
                experience: user?.metadata["experience"] ?? "",
                location: user?.metadata["location"] ?? ""
            ),
            targetRoles: graph.nodes.filter { $0.type == .role }.map(\.label),
            skills: graph.nodes.filter { $0.type == .skill }.map(\.label),
            pipeline: apps.map {
                AppExport(title: $0.label, company: $0.metadata["company"] ?? "",
                          status: $0.metadata["status"] ?? "", score: $0.metadata["score"] ?? "")
            },
            companies: companies.map {
                let key = $0.label.lowercased()
                return CompanyExport(name: $0.label,
                                     applicationCount: appCountByCompany[key] ?? 0,
                                     contactCount: contactCountByCompany[key] ?? 0)
            },
            contacts: contacts.map {
                ContactExport(name: $0.label, company: $0.metadata["company"] ?? "",
                              role: $0.metadata["role"] ?? "", status: $0.metadata["status"] ?? "")
            },
            interviews: graph.nodes.filter { $0.type == .interview }.map {
                InterviewExport(type: $0.metadata["type"] ?? "", difficulty: $0.metadata["difficulty"] ?? "",
                                score: $0.metadata["score"] ?? "")
            },
            offers: graph.nodes.filter { $0.type == .offer }.map {
                OfferExport(salary: $0.metadata["salary"] ?? "", status: $0.metadata["status"] ?? "",
                            equity: $0.metadata["equity"] ?? "")
            },
            stats: StatsExport(
                nodes: graph.nodeCount, edges: graph.edgeCount,
                companies: companies.count, applications: apps.count,
                contacts: contacts.count,
                interviews: graph.nodes.filter { $0.type == .interview }.count,
                offers: graph.nodes.filter { $0.type == .offer }.count
            )
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(export) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
