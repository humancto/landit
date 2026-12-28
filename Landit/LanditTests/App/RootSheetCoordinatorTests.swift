import Foundation
import Testing
@testable import Landit

@Suite("Root sheet desired state")
struct RootSheetDesiredTests {
    @Test func splashHidesEverything() {
        #expect(RootSheet.desired(whatsNewPending: true, weeklyPending: true, showSplash: true, isOnboardingComplete: true) == nil)
    }

    @Test func whatsNewWins() {
        #expect(RootSheet.desired(whatsNewPending: true, weeklyPending: true, showSplash: false, isOnboardingComplete: true) == .whatsNew)
        #expect(RootSheet.desired(whatsNewPending: true, weeklyPending: false, showSplash: false, isOnboardingComplete: false) == .whatsNew)
    }

    @Test func weeklyNeedsOnboarding() {
        #expect(RootSheet.desired(whatsNewPending: false, weeklyPending: true, showSplash: false, isOnboardingComplete: true) == .weeklyReview)
        #expect(RootSheet.desired(whatsNewPending: false, weeklyPending: true, showSplash: false, isOnboardingComplete: false) == nil)
        #expect(RootSheet.desired(whatsNewPending: false, weeklyPending: false, showSplash: false, isOnboardingComplete: true) == nil)
    }

    @Test func transitions() {
        let present = RootSheetCoordinator.next(presented: nil, settling: false, desired: .whatsNew)
        #expect(present.presented == .whatsNew && !present.settling)

        let handOff = RootSheetCoordinator.next(presented: .whatsNew, settling: false, desired: .weeklyReview)
        #expect(handOff.presented == nil && handOff.settling)

        let waits = RootSheetCoordinator.next(presented: nil, settling: true, desired: .weeklyReview)
        #expect(waits.presented == nil && waits.settling)

        let steady = RootSheetCoordinator.next(presented: .weeklyReview, settling: false, desired: .weeklyReview)
        #expect(steady.presented == .weeklyReview && !steady.settling)

        let idle = RootSheetCoordinator.next(presented: nil, settling: false, desired: nil)
        #expect(idle.presented == nil && !idle.settling)
    }
}

@MainActor
@Suite("Root sheet coordinator")
struct RootSheetCoordinatorTests {
    private final class DismissLog {
        var sheets: [RootSheet] = []
    }

    private func make(timeout: Duration = .seconds(60)) -> (RootSheetCoordinator, DismissLog) {
        let log = DismissLog()
        let coordinator = RootSheetCoordinator(settleTimeout: timeout) { log.sheets.append($0) }
        return (coordinator, log)
    }

    @Test func handOffWaitsForOnDismiss() {
        let (c, _) = make()
        let host = UUID()
        c.reconcile(desired: .whatsNew, host: host, hostIsKey: true)
        #expect(c.presented == .whatsNew)
        #expect(c.hostID == host)

        // What's New done, weekly pending: dismiss first, never present in the same update.
        c.reconcile(desired: .weeklyReview, host: host, hostIsKey: true)
        #expect(c.presented == nil)
        #expect(c.settling)

        c.reconcile(desired: .weeklyReview, host: host, hostIsKey: true)
        #expect(c.presented == nil)

        c.didDismiss()
        #expect(!c.settling)
        c.reconcile(desired: .weeklyReview, host: host, hostIsKey: true)
        #expect(c.presented == .weeklyReview)
    }

    @Test func onlyKeyWindowClaims() {
        let (c, _) = make()
        let background = UUID()
        let key = UUID()
        c.reconcile(desired: .weeklyReview, host: background, hostIsKey: false)
        #expect(c.presented == nil)
        #expect(c.hostID == nil)

        c.reconcile(desired: .weeklyReview, host: key, hostIsKey: true)
        #expect(c.presented == .weeklyReview)
        #expect(c.hostID == key)

        // Another key window cannot steal it.
        c.reconcile(desired: .weeklyReview, host: background, hostIsKey: true)
        #expect(c.hostID == key)
        // The host losing key status does not un-claim it.
        c.reconcile(desired: .weeklyReview, host: key, hostIsKey: false)
        #expect(c.presented == .weeklyReview)
        #expect(c.hostID == key)
    }

    @Test func userDismissClearsPendingFlag() {
        let presenter = WeeklyReviewPresenter()
        presenter.open()
        let c = RootSheetCoordinator(settleTimeout: .seconds(60)) { sheet in
            if sheet == .weeklyReview { presenter.dismiss() }
        }
        c.reconcile(desired: .weeklyReview, host: UUID(), hostIsKey: true)
        c.userDismissed()
        #expect(!presenter.isPending)
        #expect(c.presented == nil)
        #expect(c.settling)
    }

    @Test func userDismissWithNothingPresentedIsNoOp() {
        let (c, log) = make()
        c.userDismissed()
        #expect(log.sheets.isEmpty)
        #expect(!c.settling)
    }

    @Test func settleSafetyNetReleasesGate() async throws {
        let (c, _) = make(timeout: .milliseconds(20))
        let host = UUID()
        c.reconcile(desired: .weeklyReview, host: host, hostIsKey: true)
        c.reconcile(desired: nil, host: host, hostIsKey: true)
        #expect(c.settling)
        // onDismiss never arrives.
        for _ in 0..<100 where c.settling {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!c.settling)
        #expect(c.hostID == nil)
    }

    @Test func hostDisappearingReleasesPresentation() {
        let (c, _) = make()
        let host = UUID()
        c.reconcile(desired: .weeklyReview, host: host, hostIsKey: true)
        c.hostDisappeared(UUID())
        #expect(c.presented == .weeklyReview)
        c.hostDisappeared(host)
        #expect(c.presented == nil)
        #expect(c.hostID == nil)
        #expect(!c.settling)
        let other = UUID()
        c.reconcile(desired: .weeklyReview, host: other, hostIsKey: true)
        #expect(c.hostID == other)
    }
}
