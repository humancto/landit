import Foundation
import Testing
@testable import Landit

// MARK: - ApplicationAnswers: JSON Serialization Round-trip

@Test func applicationAnswersEmptyRoundTrip() {
    let answers = ApplicationAnswers()
    let json = answers.asCommonAnswersJSON()
    let restored = ApplicationAnswers.from(commonAnswersJSON: json)
    #expect(restored == answers)
}

@Test func applicationAnswersFullRoundTrip() {
    var answers = ApplicationAnswers()
    answers.firstName = "Jane"
    answers.lastName = "Smith"
    answers.email = "jane@example.com"
    answers.phone = "+1-555-000-0000"
    answers.linkedinUrl = "https://linkedin.com/in/janesmith"
    answers.githubUrl = "https://github.com/janesmith"
    answers.portfolioUrl = "https://janesmith.dev"
    answers.authorizedToWork = "yes"
    answers.requireSponsorship = "no"
    answers.yearsExperience = 7
    answers.currentCompany = "Acme Corp"
    answers.currentTitle = "Senior Engineer"
    answers.desiredSalary = "$180k"
    answers.willingToRelocate = "no"
    answers.remotePreference = "remote"
    answers.resumePath = "/Users/jane/resume.pdf"
    answers.whyThisCompanyTemplate = "I admire {company}'s mission."
    answers.customFields = ["pronouns": "she/her", "availability": "2 weeks"]

    let json = answers.asCommonAnswersJSON()
    let restored = ApplicationAnswers.from(commonAnswersJSON: json)
    #expect(restored == answers)
}

@Test func applicationAnswersJSONIsString() {
    let answers = ApplicationAnswers()
    let json = answers.asCommonAnswersJSON()
    #expect(!json.isEmpty)
    #expect(json.hasPrefix("{"))
    #expect(json.hasSuffix("}"))
}

@Test func applicationAnswersJSONKeysAreSorted() {
    var answers = ApplicationAnswers()
    answers.firstName = "Jane"
    answers.lastName = "Smith"
    answers.email = "jane@example.com"
    let json = answers.asCommonAnswersJSON()
    // With sortedKeys encoding, "email" < "firstName" < "lastName" alphabetically
    let emailIdx = json.range(of: "\"email\"")!.lowerBound
    let firstNameIdx = json.range(of: "\"firstName\"")!.lowerBound
    let lastNameIdx = json.range(of: "\"lastName\"")!.lowerBound
    #expect(emailIdx < firstNameIdx)
    #expect(firstNameIdx < lastNameIdx)
}

// MARK: - ApplicationAnswers: from(commonAnswersJSON:) — edge cases

@Test func applicationAnswersFromEmptyStringReturnsDefault() {
    let answers = ApplicationAnswers.from(commonAnswersJSON: "")
    // Should return a blank vault, not crash
    #expect(answers.firstName == nil)
    #expect(answers.email == nil)
    #expect(answers.customFields.isEmpty)
}

@Test func applicationAnswersFromInvalidJSONReturnsDefault() {
    let answers = ApplicationAnswers.from(commonAnswersJSON: "not valid json {{{")
    #expect(answers.firstName == nil)
    #expect(answers.customFields.isEmpty)
}

@Test func applicationAnswersFromPartialJSONRestoresPartial() {
    // Round-trip a struct with only firstName set — this is the canonical way to
    // test partial restore since from(commonAnswersJSON:) relies on JSONDecoder.
    var partial = ApplicationAnswers()
    partial.firstName = "Alice"
    let json = partial.asCommonAnswersJSON()
    let answers = ApplicationAnswers.from(commonAnswersJSON: json)
    #expect(answers.firstName == "Alice")
    #expect(answers.lastName == nil)
    #expect(answers.email == nil)
}

@Test func applicationAnswersFromEmptyObjectReturnsDefault() {
    let answers = ApplicationAnswers.from(commonAnswersJSON: "{}")
    #expect(answers.firstName == nil)
    #expect(answers.customFields.isEmpty)
}

// MARK: - ApplicationAnswers: Template Expansion

@Test func applicationAnswersExpandedWhyCompanyReplacesPlaceholders() {
    var answers = ApplicationAnswers()
    answers.whyThisCompanyTemplate = "I love {company}'s work on {role}."
    let expanded = answers.expandedWhyCompany(company: "Stripe", role: "payments")
    #expect(expanded == "I love Stripe's work on payments.")
}

@Test func applicationAnswersExpandedWhyCompanyNilWhenTemplateEmpty() {
    var answers = ApplicationAnswers()
    answers.whyThisCompanyTemplate = ""
    let expanded = answers.expandedWhyCompany(company: "Stripe", role: "SWE")
    #expect(expanded == nil)
}

@Test func applicationAnswersExpandedWhyCompanyNilWhenTemplateNil() {
    let answers = ApplicationAnswers()
    let expanded = answers.expandedWhyCompany(company: "Stripe", role: "SWE")
    #expect(expanded == nil)
}

@Test func applicationAnswersExpandedWhyRoleReplacesPlaceholders() {
    var answers = ApplicationAnswers()
    answers.whyThisRoleTemplate = "The {role} role at {company} is exciting because of its impact."
    let expanded = answers.expandedWhyRole(company: "Airbnb", role: "iOS Engineer")
    #expect(expanded == "The iOS Engineer role at Airbnb is exciting because of its impact.")
}

@Test func applicationAnswersExpandedWhyRoleNilWhenTemplateNil() {
    let answers = ApplicationAnswers()
    #expect(answers.expandedWhyRole(company: "ACME", role: "SWE") == nil)
}

@Test func applicationAnswersExpandedWhyRoleNilWhenTemplateEmpty() {
    var answers = ApplicationAnswers()
    answers.whyThisRoleTemplate = ""
    #expect(answers.expandedWhyRole(company: "ACME", role: "SWE") == nil)
}

@Test func applicationAnswersTemplateWithNoPlaceholdersUnchanged() {
    var answers = ApplicationAnswers()
    answers.whyThisCompanyTemplate = "I am very excited about this opportunity."
    let expanded = answers.expandedWhyCompany(company: "Stripe", role: "SWE")
    #expect(expanded == "I am very excited about this opportunity.")
}

@Test func applicationAnswersTemplateMultiplePlaceholders() {
    var answers = ApplicationAnswers()
    answers.whyThisCompanyTemplate = "{company} {company} {role}"
    let expanded = answers.expandedWhyCompany(company: "Meta", role: "PM")
    #expect(expanded == "Meta Meta PM")
}

// MARK: - ApplicationAnswers: Completeness

@Test func applicationAnswersCompletenessEmptyVaultIsZeroOrLow() {
    let answers = ApplicationAnswers()
    // Empty vault should be 0%
    #expect(answers.completenessPercent == 0)
}

@Test func applicationAnswersCompletenessFullVaultIsHigh() {
    var answers = ApplicationAnswers()
    answers.firstName = "Jane"
    answers.lastName = "Smith"
    answers.email = "jane@example.com"
    answers.phone = "+1-555-000-0000"
    answers.linkedinUrl = "https://linkedin.com/in/jane"
    answers.githubUrl = "https://github.com/jane"
    answers.portfolioUrl = "https://jane.dev"
    answers.authorizedToWork = "yes"
    answers.requireSponsorship = "no"
    answers.yearsExperience = 5
    answers.currentCompany = "ACME"
    answers.currentTitle = "Senior Engineer"
    answers.desiredSalary = "$150k"
    answers.resumePath = "/Users/jane/resume.pdf"
    answers.whyThisCompanyTemplate = "I admire {company}."
    #expect(answers.completenessPercent == 100)
}

@Test func applicationAnswersCompletenessPartialVaultIsBetween() {
    var answers = ApplicationAnswers()
    answers.firstName = "Jane"
    answers.lastName = "Smith"
    answers.email = "jane@example.com"
    // Only identity — should be > 0 but < 100
    let pct = answers.completenessPercent
    #expect(pct > 0)
    #expect(pct < 100)
}

@Test func applicationAnswersCompletenessResumePathWeightedHeavily() {
    var withResume = ApplicationAnswers()
    withResume.resumePath = "/Users/jane/resume.pdf"
    var withoutResume = ApplicationAnswers()
    withoutResume.resumePath = nil
    // Resume has weight 4 — its presence should significantly increase completeness
    #expect(withResume.completenessPercent > withoutResume.completenessPercent)
}

@Test func applicationAnswersCompletenessEmailWeightedHigher() {
    // Email has weight 3, github has weight 1
    var withEmail = ApplicationAnswers()
    withEmail.email = "jane@example.com"
    var withGithub = ApplicationAnswers()
    withGithub.githubUrl = "https://github.com/jane"
    #expect(withEmail.completenessPercent > withGithub.completenessPercent)
}

@Test func applicationAnswersCompletenessYearsExperienceIsInt() {
    // yearsExperience is Int — setting it to 0 should still count (it is non-nil)
    var answers = ApplicationAnswers()
    answers.yearsExperience = 0
    let pct = answers.completenessPercent
    #expect(pct > 0)
}

@Test func applicationAnswersCompletenessEmptyStringDoesNotCount() {
    var answers = ApplicationAnswers()
    answers.firstName = ""
    // Empty string fields should NOT count toward completeness
    #expect(answers.completenessPercent == 0)
}

// MARK: - ApplicationAnswers: customFields

@Test func applicationAnswersCustomFieldsRoundTrip() {
    var answers = ApplicationAnswers()
    answers.customFields = [
        "pronouns": "they/them",
        "availability": "immediate",
        "clearance": "none",
    ]
    let json = answers.asCommonAnswersJSON()
    let restored = ApplicationAnswers.from(commonAnswersJSON: json)
    #expect(restored.customFields["pronouns"] == "they/them")
    #expect(restored.customFields["availability"] == "immediate")
    #expect(restored.customFields["clearance"] == "none")
}

@Test func applicationAnswersCustomFieldsEmptyByDefault() {
    let answers = ApplicationAnswers()
    #expect(answers.customFields.isEmpty)
}

// MARK: - ApplicationAnswers: Equatable

@Test func applicationAnswersEquatableIdentical() {
    var a = ApplicationAnswers()
    a.firstName = "Jane"
    a.email = "jane@example.com"

    var b = ApplicationAnswers()
    b.firstName = "Jane"
    b.email = "jane@example.com"

    #expect(a == b)
}

@Test func applicationAnswersEquatableDifferent() {
    var a = ApplicationAnswers()
    a.firstName = "Jane"

    var b = ApplicationAnswers()
    b.firstName = "John"

    #expect(a != b)
}

// MARK: - ApplicationAnswers: execution preflight

@Test func applicationAnswersPreflightTreatsMissingOptionalAnswersAsWarnings() {
    let report = ApplicationAnswers().preflight()
    #expect(report.canOpen)
    #expect(report.errors.isEmpty)
    #expect(report.warnings.contains("First name is missing"))
    #expect(report.warnings.contains("Resume file is not configured"))
}

@Test func applicationAnswersPreflightRejectsMalformedEmail() {
    var answers = ApplicationAnswers()
    answers.email = "not-an-email"
    let report = answers.preflight()
    #expect(!report.canOpen)
    #expect(report.errors.contains("Email does not look valid"))
}

@Test func applicationAnswersPreflightWarnsWhenResumePathIsStale() {
    var answers = ApplicationAnswers()
    answers.email = "jane@example.com"
    answers.resumePath = FileManager.default.temporaryDirectory
        .appendingPathComponent("landit-missing-resume.pdf").path
    let report = answers.preflight()
    #expect(report.canOpen)
    #expect(report.warnings.contains("Resume file was not found at the saved path"))
}
