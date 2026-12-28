import Foundation
import Testing
@testable import Landit

@Suite("Offer share card excludes the sample offer")
struct OfferComparisonSampleShareTests {
    private func offer(_ id: String, base: Int) -> Offer {
        var o = Offer.new(company: "Co \(id)")
        o.id = id
        o.baseSalary = base
        return o
    }

    @Test func sampleOfferPlusOneRealIsNotShareable() {
        let offers = [offer(SampleData.offerIDs[0], base: 190_000), offer("real-1", base: 150_000)]
        #expect(!OfferComparisonCardModel.isShareable(offers))
        #expect(OfferComparisonCardModel.make(offers: offers, revealCompanies: false) == nil)
    }

    @Test func sampleOfferIsLeftOffCardWithTwoRealOffers() throws {
        let offers = [offer(SampleData.offerIDs[0], base: 190_000), offer("real-1", base: 150_000), offer("real-2", base: 160_000)]
        #expect(OfferComparisonCardModel.isShareable(offers))
        let model = try #require(OfferComparisonCardModel.make(offers: offers, revealCompanies: true))
        #expect(model.columns.count == 2)
    }
}
