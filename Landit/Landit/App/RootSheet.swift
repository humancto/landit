import Foundation
import Observation

/// The sheets presented from the app's root view. One `.sheet(item:)` serves all of
/// them so two sheets are never requested at once (KIN-28).
enum RootSheet: String, Identifiable, Sendable {
    case whatsNew
    case weeklyReview

    var id: String { rawValue }

    /// Which root sheet should be on screen right now, ignoring timing.
    ///
    /// Nothing during the splash. What's New wins (and, as before, does not wait for
    /// onboarding). The weekly review waits until onboarding is complete.
    nonisolated static func desired(
        whatsNewPending: Bool,
        weeklyPending: Bool,
        showSplash: Bool,
        isOnboardingComplete: Bool
    ) -> RootSheet? {
        if showSplash { return nil }
        if whatsNewPending { return .whatsNew }
        if weeklyPending && isOnboardingComplete { return .weeklyReview }
        return nil
    }
}

/// Stored presentation state for the root sheet.
///
/// `presented` only changes through `reconcile`, and a hand-off between two sheets
/// is always "dismiss, wait for `onDismiss`, then present", never both in one
/// update. Only the key window may claim a presentation, so the sheet appears in
/// exactly one window.
@MainActor @Observable
final class RootSheetCoordinator {
    static let shared = RootSheetCoordinator { sheet in
        switch sheet {
        case .whatsNew: WhatsNewPresenter.shared.dismiss()
        case .weeklyReview: WeeklyReviewPresenter.shared.dismiss()
        }
    }

    private(set) var presented: RootSheet?
    /// The window that owns the current presentation.
    private(set) var hostID: UUID?
    /// True between a dismissal and its `onDismiss` (or the safety timeout).
    private(set) var settling = false

    @ObservationIgnored private let settleTimeout: Duration
    @ObservationIgnored private let onUserDismiss: @MainActor (RootSheet) -> Void
    @ObservationIgnored private var settleTask: Task<Void, Never>?

    init(settleTimeout: Duration = .seconds(1), onUserDismiss: @escaping @MainActor (RootSheet) -> Void) {
        self.settleTimeout = settleTimeout
        self.onUserDismiss = onUserDismiss
    }

    /// Pure transition: dismiss first when the wrong sheet is up, present only when
    /// nothing is up and nothing is settling, otherwise wait.
    nonisolated static func next(
        presented: RootSheet?,
        settling: Bool,
        desired: RootSheet?
    ) -> (presented: RootSheet?, settling: Bool) {
        if let presented, desired != presented {
            return (nil, true)
        }
        if presented == nil, !settling, let desired {
            return (desired, false)
        }
        return (presented, settling)
    }

    /// Applies `next`. A new presentation is claimed only by a key window, which
    /// becomes the host; any window may start a dismissal.
    func reconcile(desired: RootSheet?, host: UUID, hostIsKey: Bool) {
        let target = Self.next(presented: presented, settling: settling, desired: desired)
        if target.presented == presented && target.settling == settling { return }

        if presented == nil, target.presented != nil {
            guard hostIsKey else { return }
            hostID = host
            presented = target.presented
            return
        }
        presented = target.presented
        if target.settling { beginSettling() }
    }

    /// The sheet's `onDismiss`: the dismissal animation has finished.
    func didDismiss() {
        settleTask?.cancel()
        settleTask = nil
        settling = false
        hostID = nil
    }

    /// The user closed the sheet (Esc / binding set to nil).
    func userDismissed() {
        guard let current = presented else { return }
        onUserDismiss(current)
        presented = nil
        beginSettling()
    }

    /// The host window went away without a dismissal callback. The pending flag
    /// stays, so the next window to become key presents the sheet again.
    func hostDisappeared(_ host: UUID) {
        guard hostID == host else { return }
        settleTask?.cancel()
        settleTask = nil
        presented = nil
        settling = false
        hostID = nil
    }

    private func beginSettling() {
        settling = true
        settleTask?.cancel()
        let timeout = settleTimeout
        // Safety net: if onDismiss never arrives the gate must not stay shut until relaunch.
        settleTask = Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            self?.settleTimedOut()
        }
    }

    private func settleTimedOut() {
        guard settling, presented == nil else { return }
        settling = false
        hostID = nil
        settleTask = nil
    }
}
