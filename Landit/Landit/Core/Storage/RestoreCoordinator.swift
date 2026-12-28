import AppKit
import Foundation
import os

/// Stops and restarts background work around a restore.
@MainActor
protocol RestoreQuiescing: AnyObject, Sendable {
    func quiesceForRestore(timeout: Duration) async throws
    func resumeAfterRestore() async
}

extension BackgroundScheduler: RestoreQuiescing {}

/// Performs the restore itself (the backup manager in production).
protocol RestoreRunning: Sendable {
    func restore(
        _ backup: BackupInfo,
        quiesce: @escaping @Sendable () async throws -> Void
    ) async throws -> RestoreOutcome
}

extension DatabaseBackupManager: RestoreRunning {}

/// Reports user-started work that must finish before a restore may start.
@MainActor
protocol RestoreBusyProviding {
    var busyReason: String? { get }
}

/// Shows the "restore complete" alert and quits the app.
@MainActor
protocol RestoreFinishing {
    func finish(message: String, outcome: RestoreOutcome)
}

/// The app's user-started writers outside the scheduler.
struct LiveRestoreBusyState: RestoreBusyProviding {
    var busyReason: String? {
        if SourcesConfigViewModel.shared.isRunning { return "Discovery is running" }
        if DataSafetyMonitor.shared.isImporting { return "An import is running" }
        if ScoringConfigViewModel.shared.isScoringUnscoredJobs { return "AI scoring is running" }
        if AssistApplyWindowController.shared.hasActiveExecution { return "Close the Assist Apply window first" }
        return nil
    }
}

struct AppRestoreFinisher: RestoreFinishing {
    func finish(message: String, outcome: RestoreOutcome) {
        // runModal() spins a nested run loop that still drains the main
        // queue, so other MainActor tasks can run and attempt writes. The
        // armed barrier rejects them; keep their error toasts off screen.
        ToastManager.shared.suppressesErrors = true
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Restore complete"
        alert.informativeText = message
        alert.addButton(withTitle: "Quit Landit")
        alert.runModal()
        NSApp.terminate(nil)
    }
}

/// Owns the restore flow's UI state and the two exits:
/// - a thrown error (always before the live DB changed): resume background
///   work, clear `isRestoring`, report that the data is unchanged;
/// - a returned outcome (the live DB was replaced): alert and quit. The
///   write barrier stays armed and `isRestoring` stays true until exit.
@MainActor @Observable
final class RestoreCoordinator {
    static let shared = RestoreCoordinator(
        quiescer: BackgroundScheduler.shared,
        busy: LiveRestoreBusyState(),
        finisher: AppRestoreFinisher(),
        makeRunner: { try DatabaseBackupManager.live() }
    )

    private(set) var isRestoring = false
    /// Error from the last restore attempt (pre-commit; data unchanged).
    var lastError: String?
    /// Set once a restore has committed; the app is about to quit.
    private(set) var completionMessage: String?

    @ObservationIgnored private let quiescer: (any RestoreQuiescing)?
    @ObservationIgnored private let busy: any RestoreBusyProviding
    @ObservationIgnored private let finisher: any RestoreFinishing
    @ObservationIgnored private let makeRunner: () throws -> any RestoreRunning
    @ObservationIgnored private var didQuiesce = false
    @ObservationIgnored private let logger = Logger(subsystem: "com.landit.app", category: "Backup")

    init(
        quiescer: (any RestoreQuiescing)?,
        busy: any RestoreBusyProviding,
        finisher: any RestoreFinishing,
        makeRunner: @escaping () throws -> any RestoreRunning
    ) {
        self.quiescer = quiescer
        self.busy = busy
        self.finisher = finisher
        self.makeRunner = makeRunner
    }

    /// Why Restore is currently disabled, if it is.
    var busyReason: String? {
        if isRestoring { return "A restore is in progress" }
        return busy.busyReason
    }

    func restore(_ backup: BackupInfo) async {
        guard !isRestoring else { return }
        lastError = nil
        isRestoring = true

        // Re-check: work may have started after the button was enabled.
        if let reason = busy.busyReason {
            isRestoring = false
            lastError = "Restore not started. \(reason) — wait for it to finish, then try again."
            return
        }

        let runner: any RestoreRunning
        do {
            runner = try makeRunner()
        } catch {
            isRestoring = false
            lastError = "Restore failed: \(error.localizedDescription). Your current data is unchanged."
            return
        }

        didQuiesce = false
        let quiescer = self.quiescer
        do {
            let outcome = try await runner.restore(backup, quiesce: { @MainActor [weak self] in
                try await quiescer?.quiesceForRestore(timeout: .seconds(30))
                self?.didQuiesce = true
            })
            // Point of no return passed: never resume, never clear isRestoring.
            completionMessage = "Restore complete — quit and reopen Landit."
            finisher.finish(message: Self.completionText(for: outcome), outcome: outcome)
        } catch {
            if didQuiesce {
                await quiescer?.resumeAfterRestore()
                didQuiesce = false
            }
            isRestoring = false
            var text = "Restore failed: \(error.localizedDescription). Your current data is unchanged."
            if let safety = (error as? RestoreError)?.safetyBackup {
                text += " A safety backup was saved as \(safety.fileName)."
            }
            lastError = text
            logger.error("Restore failed before commit: code \((error as NSError).code)")
        }
    }

    static func completionText(for outcome: RestoreOutcome) -> String {
        switch outcome {
        case let .committed(safety, warnings):
            var text = "Landit will now quit; reopen it to see your restored data."
            if let first = warnings.first {
                text += " Landit's integrity check reported a problem after restoring: \(first)."
                text += " Your previous data is saved as \(safety.fileName)."
            }
            return text
        }
    }
}
