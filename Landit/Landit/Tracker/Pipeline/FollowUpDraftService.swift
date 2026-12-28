import Foundation

/// Generates a follow-up email draft for an application. Self-healing:
/// if no AI key is configured, or the LLM call fails for any reason,
/// returns a clean template-based draft so the user is never blocked.
///
/// Output is intentionally plain — a subject line and a body. Rendering
/// and editing happens in the UI; this service is pure text generation.
struct FollowUpDraft: Equatable, Sendable {
    var subject: String
    var body: String
    var tone: FollowUpAttempt.Tone
    var source: Source  // where the text came from — useful for the UI label

    enum Source: Equatable, Sendable {
        case llm(provider: String)
        case template  // offline fallback
    }
}

actor FollowUpDraftService {
    /// Generate a draft. Never throws — always returns *something* the user
    /// can send. If the LLM is unreachable we drop back to a hand-written
    /// template that still reads like a real email.
    func generate(
        application: Application,
        tone: FollowUpAttempt.Tone,
        daysSinceApplied: Int,
        userFirstName: String = "",
        resolveClient: @MainActor @Sendable () -> (client: AIClientProtocol, modelID: String)? = {
            AIClientFactory.client(for: .coverLetter)
        }
    ) async -> FollowUpDraft {
        let company = application.company
        let role = application.title
        // Preserve local reminders and drafting without sharing provider listing data.
        if application.isHimalayas {
            return templateDraft(company: company, role: role, tone: tone,
                                 daysSinceApplied: daysSinceApplied, userFirstName: userFirstName)
        }
        // Follow-up emails are short writing tasks → smart tier via router (.coverLetter feature).
        if let resolved = await resolveClient() {
            do {
                let prompt = buildPrompt(
                    company: company,
                    role: role,
                    tone: tone,
                    daysSinceApplied: daysSinceApplied,
                    userFirstName: userFirstName
                )
                let raw = try await resolved.client.complete(
                    prompt: prompt,
                    systemPrompt: systemPrompt,
                    model: resolved.modelID,
                    timeout: 30
                )
                if let parsed = parseResponse(raw, tone: tone, provider: resolved.client.provider.rawValue) {
                    return parsed
                }
                print("[FollowUpDraftService] LLM returned unparseable response, falling back to template")
            } catch {
                print("[FollowUpDraftService] LLM failed: code \((error as NSError).code) — falling back to template")
            }
        } else {
            print("[FollowUpDraftService] No AI client configured — using template")
        }

        // Guaranteed fallback. Never crashes, never blocks the user.
        return templateDraft(
            company: company,
            role: role,
            tone: tone,
            daysSinceApplied: daysSinceApplied,
            userFirstName: userFirstName
        )
    }

    // MARK: - LLM

    private var systemPrompt: String {
        """
        You are a professional job application coach. You draft short, \
        effective follow-up emails to hiring managers and recruiters. \
        Keep tone human, never pushy, and never generic. \
        Your response MUST be in this exact format:

        SUBJECT: <one line subject>
        BODY:
        <email body — no signature block, no \"Best regards\" line>

        Do not include any other commentary, markdown, or explanations.
        """
    }

    private func buildPrompt(
        company: String,
        role: String,
        tone: FollowUpAttempt.Tone,
        daysSinceApplied: Int,
        userFirstName: String
    ) -> String {
        let nameBit = userFirstName.isEmpty ? "" : "My first name is \(userFirstName). "
        return """
        Draft a follow-up email for a job application.

        Company: \(company)
        Role: \(role)
        Days since I applied: \(daysSinceApplied)
        Tone: \(tone.displayName) — \(tone.promptHint)
        \(nameBit)
        Write the email now, using the SUBJECT/BODY format.
        """
    }

    private func parseResponse(_ raw: String, tone: FollowUpAttempt.Tone, provider: String) -> FollowUpDraft? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Find "SUBJECT:" line
        let lines = trimmed.components(separatedBy: .newlines)
        var subject = ""
        var bodyLines: [String] = []
        var inBody = false

        for line in lines {
            if !inBody {
                if line.uppercased().hasPrefix("SUBJECT:") {
                    subject = line
                        .replacingOccurrences(of: "SUBJECT:", with: "", options: .caseInsensitive)
                        .trimmingCharacters(in: .whitespaces)
                } else if line.uppercased().hasPrefix("BODY:") {
                    inBody = true
                    let rest = line
                        .replacingOccurrences(of: "BODY:", with: "", options: .caseInsensitive)
                        .trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { bodyLines.append(rest) }
                }
            } else {
                bodyLines.append(line)
            }
        }

        let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        // Be lenient — if we got a body but no subject, synthesize one
        guard !body.isEmpty else { return nil }
        if subject.isEmpty {
            subject = "Following up on my application"
        }

        return FollowUpDraft(
            subject: subject,
            body: body,
            tone: tone,
            source: .llm(provider: provider)
        )
    }

    // MARK: - Template fallback

    private func templateDraft(
        company: String,
        role: String,
        tone: FollowUpAttempt.Tone,
        daysSinceApplied: Int,
        userFirstName: String
    ) -> FollowUpDraft {
        let safeCompany = company.isEmpty ? "your team" : company
        let safeRole = role.isEmpty ? "the open role" : role
        let greeting = userFirstName.isEmpty ? "Hi there," : "Hi,"
        let timePhrase: String
        if daysSinceApplied <= 0 {
            timePhrase = "recently"
        } else if daysSinceApplied == 1 {
            timePhrase = "yesterday"
        } else {
            timePhrase = "\(daysSinceApplied) days ago"
        }

        let subject: String
        let body: String

        switch tone {
        case .polite:
            subject = "Following up on my \(safeRole) application"
            body = """
            \(greeting)

            I wanted to gently follow up on my application for the \(safeRole) role at \(safeCompany), which I submitted \(timePhrase). I'm still very interested in the opportunity and would love to learn about next steps when you have a moment.

            Happy to share anything additional that would be helpful.

            Thanks so much for your time.
            """
        case .direct:
            subject = "\(safeRole) — application status?"
            body = """
            \(greeting)

            Quick follow-up on my application for the \(safeRole) role at \(safeCompany) from \(timePhrase). Could you share where things stand and what the next step looks like?

            Thanks.
            """
        case .warm:
            subject = "Still excited about the \(safeRole) role"
            body = """
            \(greeting)

            I'm still really enthusiastic about the \(safeRole) position at \(safeCompany) — the work your team is doing genuinely resonates with what I want to build next. I applied \(timePhrase) and wanted to reach out in case my application got lost in the shuffle.

            Would love to hear what the next step might look like whenever you have a minute.
            """
        case .quick:
            subject = "Quick check-in — \(safeRole)"
            body = """
            \(greeting)

            Just a quick bump on my \(safeRole) application from \(timePhrase). Any update on next steps?

            Thanks!
            """
        }

        return FollowUpDraft(subject: subject, body: body, tone: tone, source: .template)
    }

}
