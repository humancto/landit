import Foundation
import Testing
@testable import Landit

// MARK: - Application.cleanTitle

@Test func applicationCleanTitleDecodesAmpersand() {
    let app = makeApplication(title: "Research &amp; Development Engineer")
    #expect(app.cleanTitle == "Research & Development Engineer")
}

@Test func applicationCleanTitleDecodesLtGt() {
    let app = makeApplication(title: "C&lt;Level&gt; Manager")
    #expect(app.cleanTitle == "C<Level> Manager")
}

@Test func applicationCleanTitleDecodesDecimalEntity() {
    let app = makeApplication(title: "Software Engineer &#8212; Platform")
    #expect(app.cleanTitle == "Software Engineer \u{2014} Platform")
}

@Test func applicationCleanTitleDecodesHexEntity() {
    let app = makeApplication(title: "iOS&#x2F;macOS Engineer")
    #expect(app.cleanTitle == "iOS/macOS Engineer")
}

@Test func applicationCleanTitlePlainTextUnchanged() {
    let app = makeApplication(title: "Senior Software Engineer")
    #expect(app.cleanTitle == "Senior Software Engineer")
}

@Test func applicationCleanTitleDecodesNbsp() {
    let app = makeApplication(title: "Data&nbsp;Scientist")
    #expect(app.cleanTitle == "Data Scientist")
}

// MARK: - Application.cleanCompany

@Test func applicationCleanCompanyDecodesAmpersand() {
    let app = makeApplication(company: "Johnson &amp; Johnson")
    #expect(app.cleanCompany == "Johnson & Johnson")
}

@Test func applicationCleanCompanyDecodesApos() {
    let app = makeApplication(company: "O&apos;Reilly Media")
    #expect(app.cleanCompany == "O'Reilly Media")
}

@Test func applicationCleanCompanyDecodesHexEntity() {
    let app = makeApplication(company: "Acme&#x2019;s Corp")
    #expect(app.cleanCompany == "Acme\u{2019}s Corp")
}

@Test func applicationCleanCompanyPlainTextUnchanged() {
    let app = makeApplication(company: "Stripe")
    #expect(app.cleanCompany == "Stripe")
}

@Test func applicationCleanCompanyDecodesNdash() {
    let app = makeApplication(company: "North&ndash;South Industries")
    #expect(app.cleanCompany == "North\u{2013}South Industries")
}

// MARK: - Application.cleanLocation

@Test func applicationCleanLocationNilWhenLocationNil() {
    let app = makeApplication(location: nil)
    #expect(app.cleanLocation == nil)
}

@Test func applicationCleanLocationNilWhenLocationEmpty() {
    let app = makeApplication(location: "")
    #expect(app.cleanLocation == nil)
}

@Test func applicationCleanLocationDecodesEntities() {
    let app = makeApplication(location: "San Francisco &amp; Bay Area")
    #expect(app.cleanLocation == "San Francisco & Bay Area")
}

@Test func applicationCleanLocationPlainTextUnchanged() {
    let app = makeApplication(location: "New York, NY")
    #expect(app.cleanLocation == "New York, NY")
}

@Test func applicationCleanLocationDecodesComma() {
    let app = makeApplication(location: "Los Angeles&#44; CA")
    #expect(app.cleanLocation == "Los Angeles, CA")
}

// MARK: - Application.cleanDescription

@Test func applicationCleanDescriptionDecodesAmpersand() {
    let app = makeApplication(description: "We build tools &amp; platforms.")
    #expect(app.cleanDescription == "We build tools & platforms.")
}

@Test func applicationCleanDescriptionDecodesMultipleEntities() {
    let app = makeApplication(description: "&lt;5 years exp &amp; Swift knowledge required&gt;")
    #expect(app.cleanDescription == "<5 years exp & Swift knowledge required>")
}

@Test func applicationCleanDescriptionEmptyStringUnchanged() {
    let app = makeApplication(description: "")
    #expect(app.cleanDescription == "")
}

@Test func applicationCleanDescriptionPlainTextUnchanged() {
    let app = makeApplication(description: "Join our team of talented engineers.")
    #expect(app.cleanDescription == "Join our team of talented engineers.")
}

@Test func applicationCleanDescriptionDecodesHexEntity() {
    let app = makeApplication(description: "Salary range&#x3A; $150k&#x2013;$200k")
    #expect(app.cleanDescription == "Salary range: $150k\u{2013}$200k")
}

// MARK: - Application.new factory

@Test func applicationNewSetsCorrectDefaults() {
    let app = Application.new(id: "test-id", title: "SWE", company: "Google", platform: "greenhouse")
    #expect(app.id == "test-id")
    #expect(app.title == "SWE")
    #expect(app.company == "Google")
    #expect(app.platform == "greenhouse")
    #expect(app.status == ApplicationStatus.discovered.rawValue)
    #expect(app.followUpCount == 0)
    #expect(app.skillOverlap == "[]")
    #expect(app.missingSkills == "[]")
    #expect(app.redFlags == "[]")
    #expect(app.metadata == "{}")
    #expect(app.source == "")
    #expect(app.notes == "")
    #expect(app.tags == "")
    #expect(app.tailoredResume == "")
}

@Test func applicationNewOptionalFieldsNilByDefault() {
    let app = Application.new(id: "1", title: "SWE", company: "ACME", platform: "test")
    #expect(app.url == nil)
    #expect(app.applyUrl == nil)
    #expect(app.location == nil)
    #expect(app.matchScore == nil)
    #expect(app.reasoning == nil)
    #expect(app.coverLetter == nil)
    #expect(app.appliedAt == nil)
    #expect(app.followUpDate == nil)
    #expect(app.salaryMin == nil)
    #expect(app.salaryMax == nil)
    #expect(app.datePosted == nil)
}

@Test func applicationNewWithAllOptionals() {
    let app = Application.new(
        id: "a1",
        title: "iOS Engineer",
        company: "Apple",
        platform: "greenhouse",
        url: "https://apple.com/jobs/1",
        applyUrl: "https://boards.greenhouse.io/apple/jobs/1",
        location: "Cupertino, CA",
        description: "Build great apps",
        department: "Engineering"
    )
    #expect(app.url == "https://apple.com/jobs/1")
    #expect(app.applyUrl == "https://boards.greenhouse.io/apple/jobs/1")
    #expect(app.location == "Cupertino, CA")
    #expect(app.description == "Build great apps")
    #expect(app.department == "Engineering")
}

@Test func applicationNewDiscoveredAtIsISO8601() {
    let app = Application.new(id: "1", title: "SWE", company: "ACME", platform: "test")
    let formatter = ISO8601DateFormatter()
    let date = formatter.date(from: app.discoveredAt)
    #expect(date != nil, "discoveredAt must be a valid ISO8601 date string")
}

// MARK: - Application: cleanTitle reflects real scraped data patterns

@Test func applicationCleanTitleRealWorldGreenhouse() {
    // Greenhouse sometimes HTML-encodes parentheses
    let app = makeApplication(title: "Software Engineer &#40;Backend&#41;")
    let clean = app.cleanTitle
    #expect(clean.contains("("))
    #expect(clean.contains(")"))
    #expect(clean.contains("Backend"))
}

@Test func applicationCleanTitleRealWorldLever() {
    // Lever can encode apostrophes in job titles like "Lead Engineer, Buyer's Journey"
    let app = makeApplication(title: "Lead Engineer, Buyer&#x27;s Journey")
    #expect(app.cleanTitle == "Lead Engineer, Buyer's Journey")
}

// MARK: - Helpers

private func makeApplication(
    title: String = "Software Engineer",
    company: String = "ACME Corp",
    location: String? = nil,
    description: String = ""
) -> Application {
    Application(
        id: UUID().uuidString,
        title: title,
        company: company,
        platform: "test",
        url: nil,
        applyUrl: nil,
        location: location,
        description: description,
        department: "",
        matchScore: nil,
        reasoning: nil,
        coverLetter: nil,
        skillOverlap: "[]",
        missingSkills: "[]",
        redFlags: "[]",
        improveMatch: "",
        status: ApplicationStatus.discovered.rawValue,
        appliedAt: nil,
        discoveredAt: ISO8601DateFormatter().string(from: Date()),
        lastActivity: nil,
        followUpDate: nil,
        followUpCount: 0,
        salaryMin: nil,
        salaryMax: nil,
        datePosted: nil,
        source: "",
        notes: "",
        tags: "",
        tailoredResume: "",
        metadata: "{}",
        updatedAt: nil
    )
}
