import Foundation
import Testing
@testable import Landit

@Suite("Offer comparison excludes sample data")
struct OfferComparisonPromptTests {
    private func realOffer(_ id: String, company: String, base: Int) -> Offer {
        var offer = Offer.new(company: company)
        offer.id = id
        offer.baseSalary = base
        return offer
    }

    @Test func compareSetLeavesOutSampleOffer() async throws {
        let db = try await SampleFixture.seeded()
        let store = OfferStore(database: db)
        try await store.save(realOffer("real-1", company: "Realcorp Industries", base: 150_000))

        #expect(try await store.fetchAll().count == 2)  // the list still shows the sample offer
        let set = try await OfferComparisonPrompt.compareSet(store: store)
        #expect(set.map(\.id) == ["real-1"])
        #expect(!OfferComparisonPrompt.canCompare(set))
    }

    @Test func promptWithTwoRealOffersHasNoSampleStrings() async throws {
        let db = try await SampleFixture.seeded()
        let store = OfferStore(database: db)
        try await store.save(realOffer("real-1", company: "Realcorp Industries", base: 150_000))
        try await store.save(realOffer("real-2", company: "Othercorp Holdings", base: 160_000))

        let set = try await OfferComparisonPrompt.compareSet(store: store)
        #expect(OfferComparisonPrompt.canCompare(set))
        let prompt = OfferComparisonPrompt.build(offers: set)
        #expect(prompt.contains("Realcorp Industries"))
        #expect(prompt.contains("Othercorp Holdings"))
        #expect(!prompt.contains("192000"))
        for marker in SampleData.allMarkerStrings {
            #expect(!prompt.contains(marker))
        }
    }
}
