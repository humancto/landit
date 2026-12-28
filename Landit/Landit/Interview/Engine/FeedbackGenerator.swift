import Foundation

actor FeedbackGenerator {
    /// Older sessions may contain this placeholder. Keep it off share cards.
    static let fallbackFeedbackMarker = "Could not generate detailed feedback."

    private let aiClient: AIClientProtocol
    private let modelID: String?
    private let jsonEncoder = JSONEncoder()
    private let jsonDecoder = JSONDecoder()

    init(aiClient: AIClientProtocol, modelID: String? = nil) {
        self.aiClient = aiClient
        self.modelID = modelID
    }

    func generate(
        transcript: [TranscriptEntry],
        config: InterviewConfig,
        profile: UserProfile
    ) async throws -> InterviewSession {
        let transcriptText = transcript.map { "\($0.role): \($0.text)" }.joined(separator: "\n")
        let prompt = buildPrompt(transcript: transcriptText, config: config, profile: profile)

        let rawResponse: String
        if let local = aiClient as? OllamaClient {
            rawResponse = try await local.structured(prompt: prompt, model: modelID, schema: FeedbackResponse.schema, timeout: 120)
        } else {
            rawResponse = try await aiClient.complete(prompt: prompt, systemPrompt: nil, model: modelID, timeout: 120)
        }

        // Strip markdown code fences (```json ... ```) that LLMs often wrap around JSON
        let response = rawResponse.extractJSON()

        // A malformed evaluation must never count as a real score. All three
        // callers retain the interview and offer retry when generation fails.
        guard let result = try? jsonDecoder.decode(FeedbackResponse.self, from: Data(response.utf8)),
              (0...100).contains(result.overallScore),
              !result.categories.isEmpty,
              result.categories.allSatisfy({ (0...100).contains($0.score) }),
              !result.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw AIClientError.invalidResponse }

        let transcriptJSON = (try? String(data: jsonEncoder.encode(transcript), encoding: .utf8)) ?? "[]"
        let categoryJSON = (try? String(data: jsonEncoder.encode(result.categories.map {
            CategoryScore(category: $0.name, score: $0.score, feedback: $0.feedback)
        }), encoding: .utf8)) ?? "[]"
        let strengthsJSON = (try? String(data: jsonEncoder.encode(result.strengths), encoding: .utf8)) ?? "[]"
        let weaknessesJSON = (try? String(data: jsonEncoder.encode(result.weaknesses), encoding: .utf8)) ?? "[]"
        let suggestedJSON = (try? String(data: jsonEncoder.encode(result.suggestedAnswers.map {
            SuggestedAnswer(question: $0.question, userAnswer: $0.userAnswer, betterAnswer: $0.betterAnswer)
        }), encoding: .utf8)) ?? "[]"

        return InterviewSession(
            id: UUID().uuidString,
            date: CachedFormatters.iso8601.string(from: Date()),
            durationSeconds: 0,
            interviewType: config.type.rawValue,
            difficulty: config.difficulty.rawValue,
            language: config.language.rawValue,
            overallScore: result.overallScore,
            categoryScores: categoryJSON,
            strengths: strengthsJSON,
            weaknesses: weaknessesJSON,
            suggestedAnswers: suggestedJSON,
            summary: result.summary,
            transcript: transcriptJSON,
            jobDescription: config.jobDescription,
            resumeContext: config.resumeContext,
            templateId: config.templateId,
            aiProvider: aiClient.provider.rawValue,
            aiModel: modelID ?? "default"
        )
    }

    private func buildPrompt(transcript: String, config: InterviewConfig, profile: UserProfile) -> String {
        let transcriptBlock = transcript.isEmpty
            ? "[No transcript captured — the interview was too short or audio was not processed. Score based on duration only.]"
            : String(transcript.prefix(8000))

        return """
        You are an expert interview evaluator. Analyze this \(config.type.rawValue) interview transcript.

        INTERVIEW DETAILS:
        - Type: \(config.type.rawValue)
        - Difficulty: \(config.difficulty.rawValue)
        - Language: \(config.language.rawValue)

        CANDIDATE PROFILE:
        - Name: \(profile.fullName)
        - Target roles: \(profile.targetRoles)

        JOB CONTEXT:
        \(String(config.jobDescription.prefix(2000)))

        TRANSCRIPT:
        \(transcriptBlock)

        IMPORTANT: Return ONLY raw JSON — no markdown, no code fences, no explanation. Just the JSON object:
        {"overall_score":<integer 0-100>,"categories":[{"name":"Technical","score":<0-100>,"feedback":"<1-2 sentences>"},{"name":"Communication","score":<0-100>,"feedback":"<1-2 sentences>"},{"name":"Problem Solving","score":<0-100>,"feedback":"<1-2 sentences>"},{"name":"Cultural Fit","score":<0-100>,"feedback":"<1-2 sentences>"}],"strengths":["<strength 1>","<strength 2>"],"weaknesses":["<area to improve 1>"],"suggested_answers":[{"question":"<question from transcript>","user_answer":"<what they said>","better_answer":"<improved response>"}],"summary":"<2-3 sentence overall assessment>"}
        """
    }

}

// MARK: - Response Model

private struct FeedbackResponse: Codable {
    // Constrain local decoding. Still validate all fields and scores before saving.
    static let schema = Data(#"""
    {
      "name": "interview_feedback",
      "schema": {
        "type": "object", "additionalProperties": false,
        "required": ["overall_score", "categories", "strengths", "weaknesses", "suggested_answers", "summary"],
        "properties": {
          "overall_score": {"type": "integer", "minimum": 0, "maximum": 100},
          "categories": {"type": "array", "minItems": 1, "items": {
            "type": "object", "additionalProperties": false, "required": ["name", "score", "feedback"],
            "properties": {"name": {"type": "string"}, "score": {"type": "integer", "minimum": 0, "maximum": 100},
                           "feedback": {"type": "string"}}
          }},
          "strengths": {"type": "array", "items": {"type": "string"}},
          "weaknesses": {"type": "array", "items": {"type": "string"}},
          "suggested_answers": {"type": "array", "items": {
            "type": "object", "additionalProperties": false, "required": ["question", "user_answer", "better_answer"],
            "properties": {"question": {"type": "string"}, "user_answer": {"type": "string"}, "better_answer": {"type": "string"}}
          }},
          "summary": {"type": "string", "minLength": 1}
        }
      }
    }
    """#.utf8)

    let overallScore: Int
    let categories: [FeedbackCategory]
    let strengths: [String]
    let weaknesses: [String]
    let suggestedAnswers: [SuggestedAnswerResponse]
    let summary: String

    enum CodingKeys: String, CodingKey {
        case overallScore = "overall_score"
        case categories, strengths, weaknesses
        case suggestedAnswers = "suggested_answers"
        case summary
    }
}

private struct FeedbackCategory: Codable {
    let name: String
    let score: Int
    let feedback: String
}

private struct SuggestedAnswerResponse: Codable {
    let question: String
    let userAnswer: String
    let betterAnswer: String

    enum CodingKeys: String, CodingKey {
        case question
        case userAnswer = "user_answer"
        case betterAnswer = "better_answer"
    }
}
