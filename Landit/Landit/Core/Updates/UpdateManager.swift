import Foundation
import Sparkle

/// Manages Sparkle auto-updates for Landit.
///
/// Uses the singleton pattern — NOT @Environment — to avoid the SPM release-build
/// crash that affects custom types injected via the SwiftUI environment.
@MainActor @Observable
final class UpdateManager {

    // MARK: - Singleton

    static let shared = UpdateManager()

    // MARK: - Public state (observed by SettingsView)

    /// Whether the updater is ready to check (Sparkle gates this on its own init).
    private(set) var canCheckForUpdates: Bool = false

    /// Timestamp of the most recent update check, or nil if none has occurred.
    private(set) var lastUpdateCheck: Date?

    // MARK: - Private

    private let updaterController: SPUStandardUpdaterController

    /// Prevents repeated calls to Sparkle's one-time startup method.
    private var hasStarted = false

    // The old key was written on every launch, even without user interaction.
    // Only a deliberate change of the new toggle authorizes scheduled requests.
    private static let autoCheckKey = "UpdateManager.automaticChecksOptIn.v2"
    private(set) var autoChecksEnabled: Bool = UpdateManager.automaticChecksAllowed(in: .standard)

    static func automaticChecksAllowed(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: autoCheckKey)
    }

    // MARK: - Init

    private init() {
        // Startup is explicit so the user's persisted preference is applied first.
        updaterController = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )

        // Sync canCheckForUpdates with Sparkle's readiness on the next run-loop
        // tick, after the controller has fully initialised.
        Task { @MainActor in
            self.canCheckForUpdates = self.updaterController.updater.canCheckForUpdates
        }
    }

    // MARK: - Public API

    /// Starts Sparkle after the packaged app has loaded its feed URL and key.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        // Sparkle persists this setting across upgrades. Clear any legacy
        // opt-in before the first check can attach a hardware profile.
        updaterController.updater.sendsSystemProfile = false
        // Override Sparkle's persisted legacy default before its first scheduled check.
        if updaterController.updater.automaticallyChecksForUpdates != autoChecksEnabled {
            updaterController.updater.automaticallyChecksForUpdates = autoChecksEnabled
        }
        updaterController.startUpdater()
        canCheckForUpdates = updaterController.updater.canCheckForUpdates
    }

    /// Triggers an immediate user-facing update check (shows Sparkle UI).
    func checkForUpdates() {
        guard updaterController.updater.canCheckForUpdates else { return }
        updaterController.checkForUpdates(nil)
        lastUpdateCheck = Date()
    }

    /// Enables or disables Sparkle's automatic background checks.
    ///
    /// The preference is persisted in UserDefaults so it survives relaunches.
    ///
    /// Note: The appcast feed URL is read-only after Sparkle 2.x initialises.
    /// It must be declared in Info.plist under the key `SUFeedURL`:
    ///   `https://humancto.com/landit/appcast.xml`
    func configureAutoChecks(enabled: Bool) {
        updaterController.updater.automaticallyChecksForUpdates = enabled
        autoChecksEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.autoCheckKey)
    }
}
