import Foundation

/// Offer set and prompt for the AI offer comparison. The comparison is an
/// implicit-context AI path, so its offer set excludes sample rows
/// (KIN-18): a fictional offer must never shape advice about real ones.
///
/// `OffersView.analyzeOffers()` builds its offer set and prompt from
/// `compareSet(store:)` and `build(offers:)`.
enum OfferComparisonPrompt {
    /// Minimum number of real offers needed to compare.
    static let minimumOffers = 2

    /// Caption shown when sample offers leave fewer than two real ones.
    static let notEnoughRealOffersCaption = "Add a second real offer to compare. Sample offers are left out."

    static func compareSet(store: OfferStore) async throws -> [Offer] {
        try await store.fetchAll(includeSample: false)
    }

    static func canCompare(_ offers: [Offer]) -> Bool {
        offers.count >= minimumOffers
    }

    /// The comparison prompt, identical to the one `OffersView` builds today.
    static func build(offers: [Offer]) -> String {
        var offerDescriptions = ""
        for (i, offer) in offers.enumerated() {
            let base = offer.baseSalary.map { "$\($0)" } ?? "N/A"
            let equity = offer.equityValue.map { "$\($0) over \(offer.equityVestingYears)yr" } ?? "N/A"
            let signing = offer.signingBonus.map { "$\($0)" } ?? "N/A"
            let bonus = offer.annualBonusPct.map { "\(Int($0))%" } ?? "N/A"
            let remote = offer.remotePolicy ?? "N/A"
            let pto = offer.ptoDays.map { "\($0) days" } ?? "N/A"
            let benefits = offer.benefitsNotes
            offerDescriptions += """
            Offer \(i + 1)\(offer.company.map { " (\($0))" } ?? ""): Base \(base), Equity \(equity), Signing \(signing), Annual Bonus \(bonus), \
            Remote: \(remote), PTO: \(pto), Benefits: \(benefits.isEmpty ? "N/A" : benefits)\n
            """
        }

        return """
        Compare these job offers and give me a clear recommendation. Be specific about trade-offs. \
        Consider total compensation (Year 1 and 4-year), work-life balance, growth potential, and financial security.

        \(offerDescriptions)

        Structure your response as:
        1. **Winner** — which offer is best overall and why (1-2 sentences)
        2. **Compensation Breakdown** — Year 1 and 4-year totals for each
        3. **Trade-offs** — what you give up with each choice
        4. **Negotiation Tips** — specific suggestions to improve the weaker offer
        """
    }
}
