import Foundation

// MARK: - Result Models

struct ResumeAnalysisResult: Codable, Sendable {
    let score: Int
    let summary: String
    let strengths: [String]
    let weaknesses: [String]
    let missingKeywords: [String]
    let suggestions: [String]
    let atsCompatibility: String
}

struct ResumeJobFitResult: Codable, Sendable {
    let fitScore: Int
    let matchingSkills: [String]
    let missingSkills: [String]
    let suggestions: [String]
    let tailoredSummary: String
}

// MARK: - Analyzer

actor ResumeAnalyzer {
    private let aiClient: AIClientProtocol
    private let modelID: String?

    init(aiClient: AIClientProtocol, modelID: String? = nil) {
        self.aiClient = aiClient
        self.modelID = modelID
    }

    func analyzeResume(text: String) async throws -> ResumeAnalysisResult {
        let truncated = String(text.prefix(6000))
        let prompt = """
        Analyze this resume and provide a detailed assessment. Return ONLY valid JSON matching this exact schema:
        {
            "score": <integer 0-100>,
            "summary": "<2-3 sentence overall assessment>",
            "strengths": ["<strength 1>", "<strength 2>", ...],
            "weaknesses": ["<weakness 1>", "<weakness 2>", ...],
            "missingKeywords": ["<keyword 1>", "<keyword 2>", ...],
            "suggestions": ["<actionable suggestion 1>", "<suggestion 2>", ...],
            "atsCompatibility": "<assessment of ATS-friendliness>"
        }

        Scoring guide:
        - 90-100: Exceptional — strong narrative, quantified achievements, excellent formatting
        - 70-89: Strong — good content but room for improvement
        - 50-69: Average — missing key elements or poor structure
        - Below 50: Needs significant work

        Evaluate: clarity, quantified achievements, action verbs, formatting, keyword density, ATS compatibility, overall narrative.

        RESUME TEXT:
        \(truncated)
        """
        return try await aiClient.completeJSON(prompt: prompt, systemPrompt: nil, model: modelID, type: ResumeAnalysisResult.self)
    }

    func compareToJob(resumeText: String, jobDescription: String) async throws -> ResumeJobFitResult {
        let resumeTruncated = String(resumeText.prefix(4000))
        let jobTruncated = String(jobDescription.prefix(3000))
        let prompt = """
        Compare this resume against the job description and assess fit. Return ONLY valid JSON:
        {
            "fitScore": <integer 0-100>,
            "matchingSkills": ["<skill that matches>", ...],
            "missingSkills": ["<required skill not in resume>", ...],
            "suggestions": ["<how to improve fit>", ...],
            "tailoredSummary": "<2-3 sentences on overall fit>"
        }

        RESUME:
        \(resumeTruncated)

        JOB DESCRIPTION:
        \(jobTruncated)
        """
        return try await aiClient.completeJSON(prompt: prompt, systemPrompt: nil, model: modelID, type: ResumeJobFitResult.self)
    }
}
