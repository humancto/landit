import Foundation

// MARK: - Result Models

struct LinkedInAnalysisResult: Codable, Sendable {
    let score: Int
    let headlineScore: Int
    let headlineSuggestion: String
    let aboutScore: Int
    let aboutStrengths: [String]
    let aboutSuggestions: [String]
    let experienceScore: Int
    let experienceSuggestions: [String]
    let skillsScore: Int
    let skillsSuggestions: [String]
    let overallSuggestions: [String]
    let profileCompleteness: String
}

// MARK: - Analyzer

actor LinkedInAnalyzer {
    private let aiClient: AIClientProtocol
    private let modelID: String?

    init(aiClient: AIClientProtocol, modelID: String? = nil) {
        self.aiClient = aiClient
        self.modelID = modelID
    }

    func analyze(profileText: String, targetRoles: String, skills: String) async throws -> LinkedInAnalysisResult {
        let truncated = String(profileText.prefix(6000))
        let prompt = """
        Analyze this LinkedIn profile and provide a detailed assessment. Return ONLY valid JSON:
        {
            "score": <integer 0-100 overall>,
            "headlineScore": <0-100>,
            "headlineSuggestion": "<improved headline suggestion>",
            "aboutScore": <0-100>,
            "aboutStrengths": ["<strength>", ...],
            "aboutSuggestions": ["<improvement>", ...],
            "experienceScore": <0-100>,
            "experienceSuggestions": ["<improvement>", ...],
            "skillsScore": <0-100>,
            "skillsSuggestions": ["<missing skill to add>", ...],
            "overallSuggestions": ["<top priority improvement>", ...],
            "profileCompleteness": "<assessment of completeness>"
        }

        Evaluate against best practices for someone targeting: \(targetRoles.isEmpty ? "general professional roles" : targetRoles)
        Key skills they want to highlight: \(skills.isEmpty ? "not specified" : skills)

        Scoring: 90-100 exceptional profile, 70-89 strong, 50-69 needs improvement, <50 significant gaps.

        Evaluate: headline (keyword-rich, value prop), about section (compelling narrative, keywords), experience (quantified achievements, action verbs), skills (completeness, endorsements), overall professional branding.

        LINKEDIN PROFILE TEXT:
        \(truncated)
        """
        return try await aiClient.completeJSON(prompt: prompt, systemPrompt: nil, model: modelID, type: LinkedInAnalysisResult.self)
    }
}
