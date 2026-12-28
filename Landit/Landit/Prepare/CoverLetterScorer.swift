import Foundation

struct CoverLetterScoreResult: Codable, Sendable {
    let score: Int
    let strengths: [String]
    let weaknesses: [String]
    let suggestions: [String]
    let toneAssessment: String
    let relevanceToJob: String
}

actor CoverLetterScorer {
    private let aiClient: AIClientProtocol
    private let modelID: String?

    init(aiClient: AIClientProtocol, modelID: String? = nil) {
        self.aiClient = aiClient
        self.modelID = modelID
    }

    func score(coverLetterText: String, jobDescription: String, resumeText: String) async throws -> CoverLetterScoreResult {
        let clTruncated = String(coverLetterText.prefix(4000))
        let jobTruncated = String(jobDescription.prefix(2000))
        let resumeTruncated = String(resumeText.prefix(2000))
        let prompt = """
        Score this cover letter for the given job. Return ONLY valid JSON:
        {
            "score": <integer 0-100>,
            "strengths": ["<strength>", ...],
            "weaknesses": ["<weakness>", ...],
            "suggestions": ["<actionable improvement>", ...],
            "toneAssessment": "<assessment of professional tone and voice>",
            "relevanceToJob": "<how well it addresses the specific job requirements>"
        }

        Scoring: 90-100 exceptional, 70-89 strong, 50-69 average, <50 needs work.
        Evaluate: relevance to job, compelling narrative, specific examples, professional tone, length, personalization, call to action.

        COVER LETTER:
        \(clTruncated)

        JOB DESCRIPTION:
        \(jobTruncated)

        CANDIDATE RESUME (for context):
        \(resumeTruncated)
        """
        return try await aiClient.completeJSON(prompt: prompt, systemPrompt: nil, model: modelID, type: CoverLetterScoreResult.self)
    }

    func generate(jobDescription: String, company: String, role: String, resumeText: String) async throws -> String {
        let resumeTruncated = String(resumeText.prefix(3000))
        let jobTruncated = String(jobDescription.prefix(2000))
        let prompt = """
        Write a professional cover letter for this position. Be specific, reference the company and role by name, and highlight relevant experience from the resume. Keep it to 3-4 paragraphs, professional but personable.

        Company: \(company)
        Role: \(role)

        JOB DESCRIPTION:
        \(jobTruncated)

        CANDIDATE RESUME:
        \(resumeTruncated)
        """
        return try await aiClient.complete(prompt: prompt, systemPrompt: "You are an expert career coach who writes compelling, personalized cover letters.", model: modelID)
    }
}
