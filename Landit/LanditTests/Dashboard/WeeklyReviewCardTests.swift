import AppKit
import Foundation
import Testing
@testable import Landit

@MainActor
@Suite("Weekly review card render", .serialized)
struct WeeklyReviewCardRenderTests {
    @Test(arguments: [WeeklyReview.cardPopulated, WeeklyReview.cardLarge, WeeklyReview.cardEmpty])
    func rendersPNGAt2400x1260(review: WeeklyReview) throws {
        let png = try WeeklyReviewImageExporter.renderPNG(review: review)
        #expect(Array(png.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.pixelsWide == 2400)
        #expect(rep.pixelsHigh == 1260)
    }

    @Test func fileNameIsDatedAndFileSafe() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let name = WeeklyReviewImageExporter.suggestedFileName(for: .cardPopulated, timeZone: utc)
        #expect(name == "Landit-Week-in-Review-2026-10-11.png")
        #expect(!name.contains("/") && !name.contains(":"))
    }

    @Test func percentFormatting() {
        #expect(WeeklyReviewCardView.percent(nil) == WeeklyReviewCardView.missing)
        #expect(WeeklyReviewCardView.percent(0.4) == "40%")
        #expect(WeeklyReviewCardView.percent(1) == "100%")
    }
}

// Keep render fixtures in the test target so release tests need no debug previews.
private extension WeeklyReview {
    static let cardEmpty = cardFixture(sent: 0, interviews: 0, practice: 0, responded: 0, applied: 0, streak: 0)
    static let cardPopulated = cardFixture(sent: 4, interviews: 1, practice: 2, responded: 2, applied: 5, streak: 4)
    static let cardLarge = cardFixture(sent: 128, interviews: 12, practice: 104, responded: 40, applied: 40, streak: 365)

    static func cardFixture(
        sent: Int, interviews: Int, practice: Int, responded: Int, applied: Int, streak: Int
    ) -> WeeklyReview {
        WeeklyReview(
            windowStart: Date(timeIntervalSince1970: 1_791_158_400),
            windowEnd: Date(timeIntervalSince1970: 1_791_741_600),
            applicationsSent: sent,
            interviewsThisWeek: interviews,
            practiceSessions: practice,
            responseRate: applied > 0 ? Double(responded) / Double(applied) : nil,
            respondedCount: responded,
            appliedTotal: applied,
            practiceStreak: streak,
            encouragement: "Keep going. Each application is progress.",
            rangeLabel: "Oct 5 – 11, 2026"
        )
    }
}
