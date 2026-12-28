import Foundation
import Testing
@testable import Landit

@MainActor
@Suite("Weekly review presenter")
struct WeeklyReviewPresenterTests {
    @Test func openAndDismiss() {
        let presenter = WeeklyReviewPresenter()
        #expect(!presenter.isPending)
        presenter.open()
        #expect(presenter.isPending)
        presenter.open()
        #expect(presenter.isPending)
        presenter.dismiss()
        #expect(!presenter.isPending)
    }
}
