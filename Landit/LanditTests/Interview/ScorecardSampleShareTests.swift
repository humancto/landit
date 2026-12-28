import Foundation
import Testing
@testable import Landit

@Suite("Scorecard share excludes sample sessions")
struct ScorecardSampleShareTests {
    @Test func sampleSessionIsNotShareable() {
        for id in SampleData.sessionIDs {
            let session = ScorecardFixture.session(id: id)
            #expect(!ScorecardCardModel.isShareable(session))
            #expect(!ScorecardCardModel.make(session: session, roleLabel: nil, hideRole: true).isShareable)
        }
    }

    @Test func realSessionWithSameScoreIsShareable() {
        #expect(ScorecardCardModel.isShareable(ScorecardFixture.session(id: "real-1")))
    }
}
