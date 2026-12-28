import Foundation

actor JobScorer {
    private let aiClient: AIClientProtocol
    private let modelID: String?
    private let cache: ScoringCache

    init(aiClient: AIClientProtocol, modelID: String? = nil, cache: ScoringCache = ScoringCache()) {
        self.aiClient = aiClient
        self.modelID = modelID
        self.cache = cache
    }

    func score(job: DiscoveredJob, profile: UserProfile) async throws -> ScoreResult {
        guard job.platform != "himalayas" else { throw HimalayasError.restricted }
        let prompt = buildScoringPrompt(job: job, profile: profile)

        // Check cache
        if let cached = await cache.get(prompt: prompt) {
            return cached
        }

        let result: ScoreResult = try await aiClient.completeJSON(prompt: prompt, systemPrompt: nil, model: modelID, type: ScoreResult.self)
        await cache.set(prompt: prompt, result: result)
        return result
    }

    private func buildScoringPrompt(job: DiscoveredJob, profile: UserProfile) -> String {
        let roles = profile.targetRoles.value.joined(separator: ", ")
        let primarySkills = profile.skillsPrimary.value.joined(separator: ", ")
        let secondarySkills = profile.skillsSecondary.value.joined(separator: ", ")
        let favorites = profile.favoriteCompanies.value.joined(separator: ", ")
        let resumeText = String(profile.resumeText.prefix(4000))
        let jobDesc = String(job.description.prefix(8000))

        return """
        You are a job matching engine. Be critical and honest.

        APPLICANT PROFILE:
        - Roles sought: \(roles)
        - Primary skills: \(primarySkills)
        - Secondary skills: \(secondarySkills)
        - Location preference: \(profile.location)
        - Remote only: \(profile.remoteOnly)
        - Ideal job: \(profile.idealJobDescription)
        - Favorite companies (bonus +10 if match): \(favorites)

        APPLICANT RESUME:
        \(resumeText)

        JOB POSTING:
        Title: \(job.title)
        Company: \(job.company)
        Location: \(job.location ?? "Not specified")
        \(jobDesc)

        Return this exact JSON structure:
        {
          "score": <integer 0-100>,
          "apply": <true or false>,
          "reasoning": "<one sentence explaining the score>",
          "title_match": "<how well the title matches>",
          "skill_overlap": ["<matching skills>"],
          "missing_skills": ["<skills they want that applicant lacks>"],
          "red_flags": ["<any concerns>"],
          "cover_letter": "<2-3 paragraph tailored cover letter>",
          "improve_match": "<one suggestion to improve match for this job>"
        }

        Scoring guidelines:
        - 90-100: Perfect match (role, skills, location all align)
        - 70-89: Strong match (most criteria met)
        - 50-69: Partial match (some gaps but worth considering)
        - Below 50: Poor match
        - If the company is in the favorites list, add 10 bonus points (max 100)
        - Set "apply" to true only if score >= \(profile.minMatchScore)
        """
    }
}
