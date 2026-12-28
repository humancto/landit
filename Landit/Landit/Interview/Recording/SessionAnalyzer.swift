import Foundation
import os

/// Sends a transcript to an AI provider and returns a structured `SessionAnalysis`.
/// Picks the best available provider via `AIClientFactory` using the `.analyzer` feature.
actor SessionAnalyzer {
    private let logger = Logger(subsystem: "com.landit.app", category: "SessionAnalyzer")

    // MARK: - Public API

    /// Analyzes a completed interview transcript and returns structured feedback.
    ///
    /// - Parameters:
    ///   - transcript: Array of `TranscriptSegment` objects from `TranscriptEngine`.
    ///   - interviewType: Type label (e.g. "Technical", "Behavioral").
    ///   - difficulty: Difficulty label (e.g. "Easy", "Medium", "Hard").
    /// - Returns: A fully populated `SessionAnalysis`.
    func analyze(
        transcript: [TranscriptSegment],
        interviewType: String,
        difficulty: String
    ) async throws -> SessionAnalysis {
        guard !transcript.isEmpty else {
            return SessionAnalysis.empty
        }

        // Resolve the AI client on the MainActor (required by AIClientFactory).
        // We capture the result as UncheckedSendable to cross actor boundaries safely.
        nonisolated(unsafe) var resolvedClient: AIClientProtocol? = nil
        var resolvedModelID: String = ""

        await MainActor.run {
            if let r = AIClientFactory.client(for: .analyzer) {
                resolvedClient = r.client
                resolvedModelID = r.modelID
            }
        }

        guard let client = resolvedClient else {
            throw SessionAnalyzerError.noProviderConfigured
        }

        let formattedTranscript = formatTranscript(transcript)
        let prompt = buildPrompt(
            transcript: formattedTranscript,
            interviewType: interviewType,
            difficulty: difficulty
        )

        logger.info("SessionAnalyzer: sending \(transcript.count) segments to \(resolvedModelID)")

        let rawJSON: String
        do {
            rawJSON = try await client.complete(
                prompt: prompt,
                systemPrompt: systemPrompt,
                model: resolvedModelID,
                timeout: 120
            )
        } catch {
            logger.error("SessionAnalyzer: AI call failed — \(error)")
            throw SessionAnalyzerError.aiFailed(error)
        }

        // Extract JSON block from the response (the model may wrap it in markdown fences)
        let cleanJSON = rawJSON.extractJSON()

        do {
            let data = Data(cleanJSON.utf8)
            let decoded = try JSONDecoder().decode(AIAnalysisResponse.self, from: data)
            return decoded.toSessionAnalysis(transcript: transcript)
        } catch {
            logger.error("SessionAnalyzer: JSON parse failed — \(error)\nRaw: \(cleanJSON.prefix(500))")
            throw SessionAnalyzerError.jsonParseFailed(error)
        }
    }

    // MARK: - Prompt Building

    private var systemPrompt: String {
        """
        You are an expert interview coach and evaluator. \
        Analyze the provided interview transcript and return ONLY a valid JSON object — \
        no markdown, no explanation, no preamble. \
        The JSON must exactly match the schema described in the user message.
        """
    }

    private func buildPrompt(transcript: String, interviewType: String, difficulty: String) -> String {
        """
        Analyze this \(interviewType) interview at \(difficulty) difficulty level.

        TRANSCRIPT:
        \(transcript)

        Return a JSON object with this exact schema:
        {
          "summary": "2-3 sentence overview of the candidate's performance",
          "strengths": ["strength 1", "strength 2", ...],
          "improvements": ["area to improve 1", "area to improve 2", ...],
          "keyMoments": [
            {
              "timestamp": <seconds from start as number>,
              "label": "short label like Strong Answer or Hesitation",
              "assessment": "1-2 sentences explaining why this moment was notable"
            }
          ],
          "answerScores": [
            {
              "question": "the question asked",
              "score": <0-100 integer>,
              "category": "category like Technical Depth, Communication, Problem Solving",
              "feedback": "specific feedback on this answer"
            }
          ],
          "overallScore": <0-100 integer>,
          "labels": ["tag1", "tag2", ...]
        }

        Labels should include: interview type, difficulty, techniques used (e.g. "STAR method"),
        notable behaviors (e.g. "clear communication", "hesitation", "strong examples").
        Include 4-8 labels total.
        Return ONLY the JSON object. No markdown, no extra text.
        """
    }

    private func formatTranscript(_ segments: [TranscriptSegment]) -> String {
        segments.map { segment in
            let speaker = segment.speaker == .user ? "Candidate" : "Interviewer"
            let time = String(format: "[%02d:%02d]", Int(segment.startTime) / 60, Int(segment.startTime) % 60)
            return "\(time) \(speaker): \(segment.text)"
        }.joined(separator: "\n")
    }

}

// MARK: - Private response type for decoding AI output

private struct AIKeyMoment: Codable {
    let timestamp: TimeInterval
    let label: String
    let assessment: String
}

private struct AIAnswerScore: Codable {
    let question: String
    let score: Int
    let category: String
    let feedback: String
}

private struct AIAnalysisResponse: Codable {
    let summary: String
    let strengths: [String]
    let improvements: [String]
    let keyMoments: [AIKeyMoment]
    let answerScores: [AIAnswerScore]
    let overallScore: Int
    let labels: [String]

    func toSessionAnalysis(transcript: [TranscriptSegment]) -> SessionAnalysis {
        let moments = keyMoments.map { km in
            KeyMoment(timestamp: km.timestamp, label: km.label, assessment: km.assessment)
        }
        let scores = answerScores.map { a in
            AnswerScore(question: a.question, score: a.score, category: a.category, feedback: a.feedback)
        }
        return SessionAnalysis(
            summary: summary,
            strengths: strengths,
            improvements: improvements,
            keyMoments: moments,
            answerScores: scores,
            overallScore: max(0, min(100, overallScore)),
            labels: labels
        )
    }
}

// MARK: - Errors

enum SessionAnalyzerError: Error, LocalizedError {
    case noProviderConfigured
    case aiFailed(Error)
    case jsonParseFailed(Error)

    var errorDescription: String? {
        switch self {
        case .noProviderConfigured:
            return "No AI provider configured — add an API key in Settings"
        case .aiFailed(let error):
            return "AI analysis request failed: \(error.localizedDescription)"
        case .jsonParseFailed(let error):
            return "Could not parse AI analysis response: \(error.localizedDescription)"
        }
    }
}
