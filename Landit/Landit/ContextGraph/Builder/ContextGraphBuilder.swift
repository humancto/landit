import Foundation

actor ContextGraphBuilder {
    private let database: AppDatabase

    init(database: AppDatabase = .shared) {
        self.database = database
    }

    /// Build the context graph — a complete representation of the user's
    /// career identity, assets, activity, and relationships.
    ///
    /// The on-screen graph includes sample rows (KIN-18) so a new user sees
    /// a populated graph. Anything that leaves the app (text/JSON export,
    /// AI context) must build with `includeSample: false`; see
    /// `ContextGraphViewModel.exportGraph`.
    func build(includeSample: Bool = true) async throws -> ContextGraph {
        let profileStore = ProfileStore(database: database)
        let appStore = ApplicationStore(database: database)
        let contactStore = ContactStore(database: database)
        let sessionStore = SessionStore(database: database)
        let offerStore = OfferStore(database: database)
        let docStore = DocumentStore(database: database)
        let noteStore = PrepNoteStore(database: database)

        var nodes: [GraphNode] = []
        var edges: [GraphEdge] = []
        var companyNodeIds: [String: String] = [:]
        var skillNodeIds: [String: String] = [:]

        let userNodeId = "user"
        let profile = try await profileStore.fetch()

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 1. USER — center node
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        var userMeta: [String: String] = [:]
        userMeta["role"] = profile?.currentRole ?? ""
        userMeta["email"] = profile?.email ?? ""
        if let exp = profile?.experienceYears, exp > 0 {
            userMeta["experience"] = "\(exp) years"
        }
        userMeta["location"] = profile?.location ?? ""

        let displayName = profile?.fullName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        nodes.append(GraphNode(
            id: userNodeId,
            label: displayName.isEmpty ? "You" : displayName,
            type: .user,
            position: .zero,
            isPinned: true,
            metadata: userMeta
        ))

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 2. PROFILE ATTRIBUTES — inner ring
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

        // Location
        let location = profile?.location ?? ""
        if !location.isEmpty {
            let nodeId = "attr_location"
            nodes.append(GraphNode(
                id: nodeId, label: location, type: .skill,
                position: .zero,
                metadata: ["type": "location"]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(nodeId)",
                sourceId: userNodeId, targetId: nodeId,
                relationship: .hasSkill
            ))
        }

        // Work authorization
        let workAuth = profile?.workAuthorization ?? ""
        if !workAuth.isEmpty {
            let label: String
            switch workAuth {
            case "us_citizen": label = "US Citizen"
            case "green_card": label = "Green Card"
            case "h1b_need_sponsor": label = "Needs H-1B Sponsor"
            case "ead_opt": label = "EAD/OPT"
            default: label = workAuth.replacingOccurrences(of: "_", with: " ").capitalized
            }
            let nodeId = "attr_workauth"
            nodes.append(GraphNode(
                id: nodeId, label: label, type: .skill,
                position: .zero,
                metadata: ["type": "work auth"]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(nodeId)",
                sourceId: userNodeId, targetId: nodeId,
                relationship: .hasSkill
            ))
        }

        // Target roles
        for role in profile?.targetRoles.value ?? [] where !role.isEmpty {
            let nodeId = "role_\(role.lowercased())"
            nodes.append(GraphNode(
                id: nodeId, label: role, type: .role,
                position: .zero,
                metadata: [:]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(nodeId)",
                sourceId: userNodeId, targetId: nodeId,
                relationship: .targetRole
            ))
        }

        // Skills
        let primarySkills = profile?.skillsPrimary.value ?? []
        let secondarySkills = profile?.skillsSecondary.value ?? []
        let allSkills = Array((primarySkills + secondarySkills).prefix(30))

        for skill in allSkills where !skill.isEmpty {
            let key = skill.lowercased()
            guard skillNodeIds[key] == nil else { continue }
            let nodeId = "skill_\(key)"
            skillNodeIds[key] = nodeId
            nodes.append(GraphNode(
                id: nodeId, label: skill, type: .skill,
                position: .zero,
                metadata: ["type": primarySkills.contains(skill) ? "primary" : "secondary"]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(nodeId)",
                sourceId: userNodeId, targetId: nodeId,
                relationship: .hasSkill
            ))
        }

        // Online presence (LinkedIn, GitHub, Portfolio)
        var links: [String] = []
        if let url = profile?.linkedinUrl, !url.isEmpty { links.append("LinkedIn") }
        if let url = profile?.githubUrl, !url.isEmpty { links.append("GitHub") }
        if let url = profile?.portfolioUrl, !url.isEmpty { links.append("Portfolio") }
        if !links.isEmpty {
            let nodeId = "attr_links"
            nodes.append(GraphNode(
                id: nodeId, label: links.joined(separator: " · "), type: .skill,
                position: .zero,
                metadata: ["type": "online presence", "profiles": "\(links.count)"]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(nodeId)",
                sourceId: userNodeId, targetId: nodeId,
                relationship: .hasSkill
            ))
        }

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 3. DOCUMENTS & RESUMES
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        let documents = try await docStore.fetchAll()

        // Check for resumes (from DB documents or profile resumePath)
        let resumeDocs = documents.filter { $0.docType == "resume" }
        let hasResumeFile = !(profile?.resumePath ?? "").isEmpty
        let resumeCount = resumeDocs.count + (hasResumeFile && resumeDocs.isEmpty ? 1 : 0)
        if resumeCount > 0 {
            let nodeId = "doc_resume"
            let label = resumeCount == 1 ? "Resume" : "\(resumeCount) Resumes"
            nodes.append(GraphNode(
                id: nodeId, label: label, type: .application,
                position: .zero,
                metadata: [
                    "type": "resume",
                    "count": "\(resumeCount)",
                    "file": resumeDocs.first?.fileName ?? (profile?.resumePath ?? "").components(separatedBy: "/").last ?? "",
                ]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(nodeId)",
                sourceId: userNodeId, targetId: nodeId,
                relationship: .discovered
            ))
        }

        // Cover letters
        let coverLetters = documents.filter { $0.docType == "cover_letter" }
        if !coverLetters.isEmpty {
            let nodeId = "doc_coverletter"
            nodes.append(GraphNode(
                id: nodeId, label: coverLetters.count == 1 ? "Cover Letter" : "\(coverLetters.count) Cover Letters",
                type: .application,
                position: .zero,
                metadata: ["type": "cover letter", "count": "\(coverLetters.count)"]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(nodeId)",
                sourceId: userNodeId, targetId: nodeId,
                relationship: .discovered
            ))
        }

        // Other documents (contracts, etc.)
        let otherDocs = documents.filter { $0.docType != "resume" && $0.docType != "cover_letter" }
        if !otherDocs.isEmpty {
            let byType = Dictionary(grouping: otherDocs, by: \.docType)
            for (docType, docs) in byType {
                let nodeId = "doc_\(docType)"
                let label = docType.replacingOccurrences(of: "_", with: " ").capitalized
                nodes.append(GraphNode(
                    id: nodeId, label: docs.count == 1 ? label : "\(docs.count) \(label)s",
                    type: .application,
                    position: .zero,
                    metadata: ["type": docType, "count": "\(docs.count)"]
                ))
                edges.append(GraphEdge(
                    id: "\(userNodeId)->\(nodeId)",
                    sourceId: userNodeId, targetId: nodeId,
                    relationship: .discovered
                ))
            }
        }

        // Prep notes
        let notes = try await noteStore.fetchAll(includeSample: includeSample)
        if !notes.isEmpty {
            let nodeId = "notes"
            let types = Set(notes.map(\.noteType))
            nodes.append(GraphNode(
                id: nodeId,
                label: notes.count == 1 ? "1 Prep Note" : "\(notes.count) Prep Notes",
                type: .application,
                position: .zero,
                metadata: [
                    "count": "\(notes.count)",
                    "types": types.map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", "),
                ]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(nodeId)",
                sourceId: userNodeId, targetId: nodeId,
                relationship: .discovered
            ))
        }

        // Answer vault
        let answers = profile?.commonAnswers ?? "{}"
        if answers != "{}" && !answers.isEmpty {
            if let data = answers.data(using: .utf8),
               let dict = try? JSONDecoder().decode([String: String].self, from: data),
               !dict.isEmpty {
                let nodeId = "answervault"
                nodes.append(GraphNode(
                    id: nodeId, label: "Answer Vault", type: .application,
                    position: .zero,
                    metadata: ["answers": "\(dict.count) saved"]
                ))
                edges.append(GraphEdge(
                    id: "\(userNodeId)->\(nodeId)",
                    sourceId: userNodeId, targetId: nodeId,
                    relationship: .discovered
                ))
            }
        }

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 4. ACTIONABLE COMPANIES
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        let actionableStatuses: [ApplicationStatus] = [.applied, .interviewing, .offer, .matched]
        var actionableApps: [Application] = []
        for status in actionableStatuses {
            let batch = try await appStore.fetchAll(status: status, limit: 200, includeSample: includeSample)
            actionableApps.append(contentsOf: batch.filter { !$0.isHimalayas })
        }

        struct CompanyAgg {
            var name: String
            var jobCount: Int = 0
            var statuses: Set<String> = []
            var bestScore: Int?
            var skillOverlaps: Set<String> = []
        }
        var companyAggs: [String: CompanyAgg] = [:]

        for app in actionableApps {
            let key = app.company.lowercased().trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            var agg = companyAggs[key] ?? CompanyAgg(name: app.company)
            agg.jobCount += 1
            agg.statuses.insert(app.status)
            if let score = app.matchScore, score > (agg.bestScore ?? 0) {
                agg.bestScore = score
            }
            for skill in parseJSONArray(app.skillOverlap) {
                agg.skillOverlaps.insert(skill.lowercased())
            }
            companyAggs[key] = agg
        }

        for (key, agg) in companyAggs {
            let companyNodeId = "company_\(key)"
            companyNodeIds[key] = companyNodeId

            var statusParts: [String] = []
            if agg.statuses.contains(ApplicationStatus.interviewing.rawValue) { statusParts.append("interviewing") }
            if agg.statuses.contains(ApplicationStatus.offer.rawValue) { statusParts.append("offer") }
            if agg.statuses.contains(ApplicationStatus.applied.rawValue) { statusParts.append("applied") }

            let companyMeta: [String: String] = [
                "jobs": "\(agg.jobCount)",
                "status": statusParts.joined(separator: ", "),
                "score": agg.bestScore.map(String.init) ?? "—",
            ]

            nodes.append(GraphNode(
                id: companyNodeId, label: agg.name, type: .company,
                position: .zero,
                metadata: companyMeta
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(companyNodeId)",
                sourceId: userNodeId, targetId: companyNodeId,
                relationship: .appliedTo
            ))

            for skill in agg.skillOverlaps {
                if let skillNodeId = skillNodeIds[skill] {
                    edges.append(GraphEdge(
                        id: "\(companyNodeId)->\(skillNodeId)",
                        sourceId: companyNodeId, targetId: skillNodeId,
                        relationship: .requiresSkill
                    ))
                }
            }
        }

        var appToCompany: [String: String] = [:]
        for app in actionableApps {
            let key = app.company.lowercased().trimmingCharacters(in: .whitespaces)
            if let cid = companyNodeIds[key] { appToCompany[app.id] = cid }
        }

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 5. CONTACTS & NETWORK
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        let contacts = try await contactStore.fetchAll(includeSample: includeSample)
        let contactIDs = Set(contacts.map(\.id))
        for contact in contacts {
            let contactNodeId = "contact_\(contact.id)"
            nodes.append(GraphNode(
                id: contactNodeId, label: contact.name, type: .contact,
                position: .zero,
                metadata: [
                    "company": contact.company ?? "",
                    "role": contact.role ?? "",
                    "status": contact.connectionStatus,
                ]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(contactNodeId)",
                sourceId: userNodeId, targetId: contactNodeId,
                relationship: .knowsContact
            ))

            if let company = contact.company {
                let companyKey = company.lowercased().trimmingCharacters(in: .whitespaces)
                if let companyNodeId = companyNodeIds[companyKey] {
                    edges.append(GraphEdge(
                        id: "\(contactNodeId)->\(companyNodeId)",
                        sourceId: contactNodeId, targetId: companyNodeId,
                        relationship: .worksAt
                    ))
                }
            }

            // Skip referrers outside this graph (for example a sample
            // contact left out of an export build) so no edge dangles.
            if let referrerId = contact.referredBy, contactIDs.contains(referrerId) {
                edges.append(GraphEdge(
                    id: "\(contactNodeId)->contact_\(referrerId)",
                    sourceId: contactNodeId, targetId: "contact_\(referrerId)",
                    relationship: .referredBy
                ))
            }
        }

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 6. INTERVIEW PERFORMANCE — aggregated
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        let sessions = try await sessionStore.fetchAll(limit: 200, includeSample: includeSample)
        if !sessions.isEmpty {
            let byType = Dictionary(grouping: sessions, by: \.interviewType)
            for (interviewType, typeSessions) in byType {
                let avgScore = typeSessions.map(\.overallScore).reduce(0, +) / max(1, typeSessions.count)
                let totalDuration = typeSessions.map(\.durationSeconds).reduce(0, +)
                let mins = totalDuration / 60

                let sessionNodeId = "interview_\(interviewType)"
                let label = "\(typeSessions.count) \(interviewType.capitalized)"
                nodes.append(GraphNode(
                    id: sessionNodeId, label: label, type: .interview,
                    position: .zero,
                    metadata: [
                        "sessions": "\(typeSessions.count)",
                        "avg score": "\(avgScore)",
                        "total time": mins > 0 ? "\(mins) min" : "< 1 min",
                    ]
                ))

                var linkedToCompany = false
                for session in typeSessions {
                    if let appId = session.applicationId, let companyNodeId = appToCompany[appId] {
                        edges.append(GraphEdge(
                            id: "\(sessionNodeId)->\(companyNodeId)_\(session.id)",
                            sourceId: sessionNodeId, targetId: companyNodeId,
                            relationship: .interviewedAt
                        ))
                        linkedToCompany = true
                    }
                }
                if !linkedToCompany {
                    edges.append(GraphEdge(
                        id: "\(sessionNodeId)->\(userNodeId)",
                        sourceId: sessionNodeId, targetId: userNodeId,
                        relationship: .interviewedAt
                    ))
                }
            }
        }

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 7. OFFERS
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        let offers = try await offerStore.fetchAll(includeSample: includeSample)
        for offer in offers {
            let offerNodeId = "offer_\(offer.id)"
            let targetNodeId = offer.applicationId.flatMap { appToCompany[$0] } ?? userNodeId
            let normalizedCompany = offer.company?.trimmingCharacters(in: .whitespacesAndNewlines)
            let offerLabel = (normalizedCompany?.isEmpty == false) ? (normalizedCompany ?? "Offer") : "Offer"
            nodes.append(GraphNode(
                id: offerNodeId, label: offerLabel, type: .offer,
                position: .zero,
                metadata: [
                    "salary": offer.baseSalary.map { "$\($0)" } ?? "—",
                    "status": offer.status,
                    "equity": offer.equityValue.map { "$\($0)" } ?? "—",
                    "company": offer.company ?? "",
                ]
            ))
            edges.append(GraphEdge(
                id: "\(offerNodeId)->\(targetNodeId)",
                sourceId: offerNodeId, targetId: targetNodeId,
                relationship: .receivedOffer, weight: 2.0
            ))
        }

        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        // 8. PIPELINE SUMMARY
        // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
        let totalApps = try await appStore.count(includeSample: includeSample)
        if totalApps > 0 {
            let pipelineNodeId = "pipeline"
            nodes.append(GraphNode(
                id: pipelineNodeId, label: "Pipeline", type: .application,
                position: .zero,
                metadata: [
                    "total": "\(totalApps) jobs tracked",
                    "actionable": "\(actionableApps.count) active",
                ]
            ))
            edges.append(GraphEdge(
                id: "\(userNodeId)->\(pipelineNodeId)",
                sourceId: userNodeId, targetId: pipelineNodeId,
                relationship: .discovered
            ))
        }

        return ContextGraph(nodes: nodes, edges: edges)
    }

    private func parseJSONArray(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let arr = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return arr
    }
}
