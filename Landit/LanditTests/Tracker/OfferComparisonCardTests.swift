import AppKit
import Foundation
import Testing
@testable import Landit

private enum OfferCardFixture {
    static let names = ["Zorblax Industries", "Quillfeather Labs", "Brontide Systems"]

    static func offers(count: Int = 3) -> [Offer] {
        (0..<count).map { i in
            var offer = Offer.new(company: names[i % names.count])
            offer.baseSalary = 180_000 + i * 10_000
            offer.equityValue = 400_000
            offer.equityVestingYears = 4
            offer.signingBonus = 20_000
            offer.annualBonusPct = 10
            // Free text that names the company must never leak into an anonymized card.
            offer.remotePolicy = "Hybrid, 3 days at the \(names[i % names.count]) office"
            offer.ptoDays = 20
            offer.notes = "Recruiter at \(names[i % names.count])"
            offer.benefitsNotes = "\(names[i % names.count]) 401k match"
            return offer
        }
    }

    static func model(_ offers: [Offer] = offers(), reveal: Bool, fallbacks: [String: String] = [:])
        -> OfferComparisonCardModel? {
        OfferComparisonCardModel.make(
            offers: offers, revealCompanies: reveal, companyFallbacks: fallbacks,
            locale: Locale(identifier: "en_US"),
            now: Date(timeIntervalSince1970: 1_791_000_000),
            timeZone: TimeZone(identifier: "UTC")!
        )
    }
}

/// Every String reachable from the model.
private func allStrings(_ value: Any) -> [String] {
    if let s = value as? String { return [s] }
    return Mirror(reflecting: value).children.flatMap { allStrings($0.value) }
}

private func mentionsAnyName(_ model: OfferComparisonCardModel, _ names: [String]) -> Bool {
    let words = names.flatMap { $0.split(separator: " ").map { $0.lowercased() } }
    return allStrings(model).contains { text in
        let lower = text.lowercased()
        return words.contains { lower.contains($0) }
    }
}

@Suite("Offer comparison card model")
struct OfferComparisonCardModelTests {
    @Test func anonymizedModelContainsNoCompanyNames() throws {
        let model = try #require(OfferCardFixture.model(reveal: false))
        #expect(!mentionsAnyName(model, OfferCardFixture.names))
        #expect(model.columns.map(\.label) == ["Offer A", "Offer B", "Offer C"])
        #expect(!model.companiesRevealed)
    }

    @Test func anonymizedModelIgnoresApplicationFallbacks() throws {
        var offers = OfferCardFixture.offers(count: 2)
        offers[0].company = nil
        let model = try #require(OfferCardFixture.model(offers, reveal: false, fallbacks: [offers[0].id: "Zorblax Industries"]))
        #expect(!mentionsAnyName(model, OfferCardFixture.names))
    }

    @Test func revealedModelShowsCompanyNames() throws {
        let model = try #require(OfferCardFixture.model(reveal: true))
        #expect(model.columns.map(\.label) == OfferCardFixture.names)
        #expect(model.companiesRevealed)
    }

    @Test func revealedFallsBackToApplicationCompanyThenLetter() throws {
        var offers = OfferCardFixture.offers(count: 3)
        offers[0].company = nil
        offers[1].company = "   "
        offers[2].company = nil
        let model = try #require(OfferCardFixture.model(offers, reveal: true, fallbacks: [offers[1].id: "Quillfeather Labs"]))
        #expect(model.columns.map(\.label) == ["Offer A", "Quillfeather Labs", "Offer C"])
    }

    @Test func longCompanyNameTruncated() throws {
        var offers = OfferCardFixture.offers(count: 2)
        offers[0].company = String(repeating: "x", count: 60)
        let model = try #require(OfferCardFixture.model(offers, reveal: true))
        #expect(model.columns[0].label.count == OfferComparisonCardModel.maxLabelLength)
        #expect(model.columns[0].label.hasSuffix("…"))
    }

    @Test(arguments: [0, 1])
    func fewerThanTwoOffersIsNotShareable(count: Int) {
        #expect(OfferCardFixture.model(OfferCardFixture.offers(count: count), reveal: false) == nil)
    }

    @Test func capsAtThreeOffersInDisplayOrder() throws {
        let offers = OfferCardFixture.offers(count: 3) + [Offer.new(company: "Fourth Co")]
        let model = try #require(OfferCardFixture.model(offers, reveal: true))
        #expect(model.columns.count == 3)
        #expect(!allStrings(model).contains { $0.contains("Fourth") })
    }

    @Test func numbersUseExistingOfferMath() throws {
        let offers = OfferCardFixture.offers(count: 2)
        let model = try #require(OfferCardFixture.model(offers, reveal: false))
        // 180k base + 100k equity/yr + 18k bonus + 20k signing.
        #expect(offers[0].totalFirstYearComp == 318_000)
        #expect(model.columns[0].base == "$180k")
        #expect(model.columns[0].equity == "$100k")
        #expect(model.columns[0].bonus == "$38k")
        #expect(model.columns[0].total == "$318k")
        #expect(model.columns[0].pto == "20 days")
        #expect(model.columns[0].remote == "Hybrid")
        #expect(!model.columns[0].isTop)
        #expect(model.columns[1].isTop)
    }

    @Test func missingValuesShowDash() throws {
        let offers = [Offer.new(company: "A"), Offer.new(company: "B")]
        let model = try #require(OfferCardFixture.model(offers, reveal: false))
        let column = model.columns[0]
        #expect([column.base, column.equity, column.bonus, column.remote, column.pto].allSatisfy { $0 == "—" })
        #expect(column.total == "$0")
        // Tied totals: no column is highlighted as the winner.
        #expect(!model.columns.contains { $0.isTop })
    }

    @Test(arguments: [
        ("Fully remote", "Remote"),
        ("Remote-first at Zorblax", "Remote"),
        ("Hybrid (remote Fridays)", "Hybrid"),
        ("No remote, Zorblax HQ", "On-site"),
        ("On-site in Austin", "On-site"),
        ("5 days in office", "On-site"),
        ("Flexible", "—"),
        ("", "—"),
    ])
    func remotePolicyIsCanonicalized(input: String, expected: String) {
        #expect(OfferComparisonCardModel.remoteCategory(input) == expected)
    }

    @Test func compactCurrencyFormats() {
        let us = Locale(identifier: "en_US")
        #expect(OfferComparisonCardModel.compactCurrency(185_400, locale: us) == "$185k")
        #expect(OfferComparisonCardModel.compactCurrency(1_250_000, locale: us) == "$1.25M")
        #expect(OfferComparisonCardModel.compactCurrency(900, locale: us) == "$900")
    }

    @Test func offerMathHelpersMatchTotal() {
        var offer = Offer.new()
        offer.baseSalary = 100_000
        offer.equityValue = 50_000
        offer.equityVestingYears = 0
        offer.annualBonusPct = 5
        #expect(offer.equityPerYear == 50_000)
        #expect(offer.annualBonusAmount == 5_000)
        #expect(offer.totalFirstYearComp == 155_000)
        #expect(Offer.new().equityPerYear == nil)
        #expect(Offer.new().annualBonusAmount == nil)
    }

    @Test @MainActor func fileNameUsesDateOnly() throws {
        let model = try #require(OfferCardFixture.model(reveal: true))
        let name = OfferComparisonImageExporter.suggestedFileName(for: model)
        #expect(name == "Landit-Offer-Comparison-2026-10-03.png")
    }
}

@MainActor
@Suite("Offer comparison card render", .serialized)
struct OfferComparisonCardRenderTests {
    @Test(arguments: [false, true])
    func rendersPNGAt2400x1260(reveal: Bool) throws {
        let model = try #require(OfferCardFixture.model(reveal: reveal))
        let png = try OfferComparisonImageExporter.renderPNG(model: model)
        #expect(Array(png.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.pixelsWide == 2400)
        #expect(rep.pixelsHigh == 1260)
    }
}
