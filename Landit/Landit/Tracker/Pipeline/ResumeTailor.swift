import Foundation

actor ResumeTailor {
    private let aiClient: AIClientProtocol
    private let modelID: String?

    init(aiClient: AIClientProtocol, modelID: String? = nil) {
        self.aiClient = aiClient
        self.modelID = modelID
    }

    func tailor(job: Application, profile: UserProfile) async throws -> String {
        guard !job.isHimalayas else { throw HimalayasError.restricted }
        let prompt = """
        Tailor this resume for the specific job posting below.
        Rewrite the professional summary and reorder/reword bullet points to emphasize relevance.
        Keep the same structure and facts — do not fabricate experience.

        ORIGINAL RESUME:
        \(String(profile.resumeText.prefix(5000)))

        TARGET JOB:
        Title: \(job.title)
        Company: \(job.company)
        Description: \(String(job.description.prefix(4000)))

        Return ONLY the tailored resume text. No explanations or commentary.
        """

        return try await aiClient.complete(prompt: prompt, systemPrompt: nil, model: modelID, timeout: 90)
    }
}
