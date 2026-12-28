import Foundation

actor CoverLetterGenerator {
    private let aiClient: AIClientProtocol
    private let modelID: String?

    init(aiClient: AIClientProtocol, modelID: String? = nil) {
        self.aiClient = aiClient
        self.modelID = modelID
    }

    func generate(job: Application, profile: UserProfile) async throws -> String {
        guard !job.isHimalayas else { throw HimalayasError.restricted }
        let prompt = """
        Write a professional, tailored cover letter for this job application.

        APPLICANT:
        - Name: \(profile.fullName)
        - Target roles: \(profile.targetRoles)
        - Primary skills: \(profile.skillsPrimary)
        - Location: \(profile.location)

        RESUME:
        \(String(profile.resumeText.prefix(3000)))

        JOB:
        - Title: \(job.title)
        - Company: \(job.company)
        - Location: \(job.location ?? "Not specified")
        - Description: \(String(job.description.prefix(4000)))

        Write 2-3 paragraphs. Be specific about how the applicant's experience matches the role.
        Do NOT include placeholder text or brackets. Return ONLY the cover letter text.
        """

        return try await aiClient.complete(prompt: prompt, systemPrompt: nil, model: modelID, timeout: 60)
    }
}
