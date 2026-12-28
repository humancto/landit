import Foundation

// MARK: - Result Models

struct ContractAnalysisResult: Codable, Sendable {
    let documentType: String
    let summary: String
    let keyTerms: [KeyTerm]
    let obligations: [Obligation]
    let pitfalls: [Pitfall]
    let unusualClauses: [UnusualClause]
    let overallRisk: String
    let suggestedAmendments: [Amendment]
}

struct KeyTerm: Codable, Sendable, Identifiable {
    var id: String { term }
    let term: String
    let definition: String
    let plainEnglish: String
}

struct Obligation: Codable, Sendable, Identifiable {
    var id: String { description }
    let description: String
    let severity: String
    let deadline: String
}

struct Pitfall: Codable, Sendable, Identifiable {
    var id: String { String(clause.prefix(50)) + String(risk.prefix(20)) }
    let clause: String
    let risk: String
    let severity: String
    let explanation: String
    let suggestedAmendment: String
}

struct UnusualClause: Codable, Sendable, Identifiable {
    var id: String { String(clause.prefix(60)) }
    let clause: String
    let whyUnusual: String
    let recommendation: String
}

struct Amendment: Codable, Sendable, Identifiable {
    var id: String { String(originalText.prefix(60)) }
    let originalText: String
    let suggestedText: String
    let reason: String
}

// MARK: - Analyzer

actor ContractAnalyzer {
    private let aiClient: AIClientProtocol
    private let modelID: String?

    init(aiClient: AIClientProtocol, modelID: String? = nil) {
        self.aiClient = aiClient
        self.modelID = modelID
    }

    func analyze(contractText: String) async throws -> ContractAnalysisResult {
        let truncated = String(contractText.prefix(8000))
        let prompt = """
        Analyze this legal document/contract. Act as a legal advisor helping a job candidate understand what they're signing. Return ONLY valid JSON:
        {
            "documentType": "<NDA, Employment Agreement, Non-Compete, Offer Letter, Contractor Agreement, etc.>",
            "summary": "<2-3 sentence plain English summary of what this document does>",
            "keyTerms": [{"term": "<legal term>", "definition": "<formal definition>", "plainEnglish": "<simple explanation>"}],
            "obligations": [{"description": "<what you must do/not do>", "severity": "<low/medium/high>", "deadline": "<timeframe or ongoing>"}],
            "pitfalls": [{"clause": "<exact or paraphrased clause text>", "risk": "<what could go wrong>", "severity": "<low/medium/high>", "explanation": "<why this matters in plain English>", "suggestedAmendment": "<how to modify this clause to be fairer>"}],
            "unusualClauses": [{"clause": "<clause text>", "whyUnusual": "<why this is non-standard>", "recommendation": "<what to do about it>"}],
            "overallRisk": "<low/medium/high>",
            "suggestedAmendments": [{"originalText": "<original clause>", "suggestedText": "<proposed replacement>", "reason": "<why this change is recommended>"}]
        }

        Focus on:
        - Non-compete scope and duration (flag if > 1 year or geographically broad)
        - IP assignment clauses (especially for side projects and prior work)
        - Termination conditions and severance
        - Confidentiality scope (flag if overly broad)
        - Arbitration/dispute resolution (flag mandatory arbitration)
        - Non-solicitation clauses
        - At-will employment caveats
        - Any clauses that disproportionately favor the employer

        DOCUMENT TEXT:
        \(truncated)
        """
        return try await aiClient.completeJSON(prompt: prompt, systemPrompt: nil, model: modelID, type: ContractAnalysisResult.self)
    }
}
