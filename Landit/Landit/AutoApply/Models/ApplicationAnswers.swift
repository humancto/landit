import Foundation

/// Structured vault of answers to common job application fields.
///
/// This is the single source of truth that feeds both:
/// - **Phase B** (WKWebView Assist Apply) — JS injection prefills form fields
/// - **Phase C** (Playwright Greenhouse/Lever/Ashby) — Python script reads via JSON stdin
///
/// We deliberately do NOT introduce a new table. The existing `userProfile`
/// row already has `commonAnswers: String` (a JSON object column). This struct
/// is just a typed view over that column — hydrate from JSON on read, serialize
/// on write. Keeping it in one row means "your profile" and "your answers" stay
/// consistent and migrate together.
///
/// Every field is optional because users build the vault incrementally. The
/// assist-apply UI should never error on missing data — it just skips fields
/// that have no answer and highlights them for the human to fill in.
struct ApplicationAnswers: Codable, Sendable, Equatable {
    // MARK: - Identity (mirrored from UserProfile, but can be overridden per-vault)
    var firstName: String?
    var lastName: String?
    var email: String?
    var phone: String?

    // MARK: - Location
    var addressLine1: String?
    var addressLine2: String?
    var city: String?
    var state: String?
    var postalCode: String?
    var country: String?

    // MARK: - Links
    var linkedinUrl: String?
    var githubUrl: String?
    var portfolioUrl: String?
    var twitterUrl: String?
    var otherUrl: String?

    // MARK: - Work authorization
    /// "yes" / "no" — answer to "are you legally authorized to work in [country]?"
    var authorizedToWork: String?
    /// "yes" / "no" — answer to "will you now or in the future require sponsorship?"
    var requireSponsorship: String?

    // MARK: - Demographics (EEOC, all optional, "prefer not to say" is valid)
    var gender: String?
    var race: String?
    var veteranStatus: String?
    var disabilityStatus: String?
    var hispanicLatino: String?

    // MARK: - Work preferences
    var yearsExperience: Int?
    var currentCompany: String?
    var currentTitle: String?
    var noticePeriod: String?         // "Immediate", "2 weeks", "1 month", etc.
    var desiredSalary: String?        // Freeform — "$150k", "150000", "negotiable"
    var willingToRelocate: String?    // "yes" / "no"
    var remotePreference: String?     // "remote", "hybrid", "onsite", "flexible"
    var earliestStartDate: String?    // ISO date or freeform

    // MARK: - Files
    /// Absolute path to a local resume PDF. Used by the WKWebView fill script
    /// to attach the file via the <input type="file"> element.
    var resumePath: String?
    /// Absolute path to a local cover letter file (optional).
    var coverLetterPath: String?

    // MARK: - Templates
    /// A reusable "why this company" template. Supports `{company}` placeholder
    /// which the fill script substitutes with the actual company name at apply time.
    var whyThisCompanyTemplate: String?
    /// A reusable "why this role" template. Same `{company}`/`{role}` placeholders.
    var whyThisRoleTemplate: String?

    // MARK: - How did you hear about us
    var referralSource: String?       // "LinkedIn", "company website", etc.

    // MARK: - Custom / freeform
    /// Open-ended key→value store for one-off questions we haven't modeled.
    /// UI lets the user add pairs manually ("pronouns" → "they/them", etc.).
    var customFields: [String: String] = [:]

    // MARK: - JSON (de)serialization via UserProfile.commonAnswers

    /// Parse an `ApplicationAnswers` out of the `commonAnswers` JSON string
    /// stored on `UserProfile`. Returns an empty vault if the string is blank
    /// or not valid JSON — we never want to crash on malformed data.
    static func from(commonAnswersJSON raw: String) -> ApplicationAnswers {
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else {
            return ApplicationAnswers()
        }
        return (try? JSONDecoder().decode(ApplicationAnswers.self, from: data))
            ?? ApplicationAnswers()
    }

    /// Serialize the vault back to a JSON string suitable for writing into
    /// `UserProfile.commonAnswers`. Deterministic key ordering so saves don't
    /// thrash git diffs / sync timestamps.
    func asCommonAnswersJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let s = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return s
    }

    // MARK: - Template expansion

    /// Expand `{company}` and `{role}` placeholders in the "why this company"
    /// template. Returns nil if the template is empty, so callers can skip
    /// the field rather than filling in a string full of literal `{company}`.
    func expandedWhyCompany(company: String, role: String) -> String? {
        guard let t = whyThisCompanyTemplate, !t.isEmpty else { return nil }
        return t
            .replacingOccurrences(of: "{company}", with: company)
            .replacingOccurrences(of: "{role}", with: role)
    }

    func expandedWhyRole(company: String, role: String) -> String? {
        guard let t = whyThisRoleTemplate, !t.isEmpty else { return nil }
        return t
            .replacingOccurrences(of: "{company}", with: company)
            .replacingOccurrences(of: "{role}", with: role)
    }

    // MARK: - Completeness

    /// Heuristic "how filled in is the vault?" — used by the UI to show a
    /// progress meter nudging users to finish setup. Weights are rough but
    /// correlate with what ~90% of Greenhouse/Lever forms actually ask.
    var completenessPercent: Int {
        var score = 0
        var weight = 0

        func check<T>(_ field: T?, weight w: Int) {
            weight += w
            if let s = field as? String, !s.isEmpty { score += w }
            else if field is Int { score += w }
            else if field != nil, !(field is String) { score += w }
        }

        check(firstName, weight: 2)
        check(lastName, weight: 2)
        check(email, weight: 3)
        check(phone, weight: 2)
        check(linkedinUrl, weight: 2)
        check(githubUrl, weight: 1)
        check(portfolioUrl, weight: 1)
        check(authorizedToWork, weight: 3)
        check(requireSponsorship, weight: 3)
        check(yearsExperience, weight: 2)
        check(currentCompany, weight: 1)
        check(currentTitle, weight: 1)
        check(desiredSalary, weight: 1)
        check(resumePath, weight: 4)
        check(whyThisCompanyTemplate, weight: 2)

        guard weight > 0 else { return 0 }
        return Int((Double(score) / Double(weight)) * 100)
    }
}
