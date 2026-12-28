import Foundation
import Observation
import os

/// Pure decision for whether to show the What's New sheet on this launch.
enum WhatsNewDecision: Equatable {
    /// Show the sheet; record the version when the user dismisses it.
    case show
    /// Do not show, but record the current version as seen now.
    case recordSilently
    /// Do nothing (already seen, or the running version is unknown).
    case skip
}

enum WhatsNewPolicy {
    /// - Parameters:
    ///   - currentVersion: `CFBundleShortVersionString` of the running app. Nil
    ///     for `swift build` / `swift test` binaries, which have no Info.plist.
    ///   - lastSeenVersion: value stored under `UserDefaultsKey.lastSeenWhatsNewVersion`.
    ///   - isOnboardingComplete: onboarding state at launch. A missing key with
    ///     onboarding already complete means an existing user who updated from a
    ///     build that predates this feature; with onboarding incomplete it means
    ///     a fresh install, which should never see "what's new".
    ///   - notes: release notes bundled into the binary.
    static func decide(
        currentVersion: String?,
        lastSeenVersion: String?,
        isOnboardingComplete: Bool,
        notes: ReleaseNotes?
    ) -> WhatsNewDecision {
        guard let currentVersion, !currentVersion.isEmpty else { return .skip }
        if lastSeenVersion == currentVersion { return .skip }
        guard isOnboardingComplete else { return .recordSilently }
        // Never show stale or empty notes for a different version.
        guard let notes, notes.version == currentVersion, !notes.isEmpty else { return .recordSilently }
        return .show
    }
}

/// Decides once per launch whether to present the What's New sheet and
/// persists the dismissal so each version's sheet appears at most once.
@MainActor @Observable
final class WhatsNewPresenter {
    static let shared = WhatsNewPresenter(
        defaults: .standard,
        currentVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        notes: BundledReleaseNotes.current,
        isOnboardingComplete: AppState.shared.isOnboardingComplete
    )

    private static let logger = Logger(subsystem: "com.landit.app", category: "WhatsNew")

    /// True while the sheet should be on screen.
    private(set) var isPending: Bool
    let notes: ReleaseNotes?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let currentVersion: String?

    init(defaults: UserDefaults, currentVersion: String?, notes: ReleaseNotes?, isOnboardingComplete: Bool) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.notes = notes

        let decision = WhatsNewPolicy.decide(
            currentVersion: currentVersion,
            lastSeenVersion: defaults.string(forKey: UserDefaultsKey.lastSeenWhatsNewVersion),
            isOnboardingComplete: isOnboardingComplete,
            notes: notes
        )
        switch decision {
        case .show:
            isPending = true
        case .recordSilently:
            isPending = false
            if let currentVersion {
                defaults.set(currentVersion, forKey: UserDefaultsKey.lastSeenWhatsNewVersion)
            }
        case .skip:
            isPending = false
        }
        Self.logger.debug("What's New decision: \(String(describing: decision), privacy: .public)")
    }

    /// Hides the sheet and records the running version so it never reappears.
    func dismiss() {
        isPending = false
        if let currentVersion {
            defaults.set(currentVersion, forKey: UserDefaultsKey.lastSeenWhatsNewVersion)
        }
    }
}
