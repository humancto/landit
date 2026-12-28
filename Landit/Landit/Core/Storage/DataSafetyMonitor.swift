import Foundation
import os

/// Result of the launch-time database probe.
struct LaunchProbe: Sendable, Equatable {
    var recovery: RecoveryInfo?
    var integrityIssues: [String]?
}

/// Launch-time data safety state (integrity check, recovery notice) and
/// flags for user-started writers that block a restore.
@MainActor @Observable
final class DataSafetyMonitor {
    static let shared = DataSafetyMonitor()

    /// True while Settings → Import JSON is writing.
    var isImporting = false
    /// Non-nil when the launch integrity check found problems.
    var integrityIssues: [String]?
    /// Set when this launch rebuilt an empty database after a failure.
    var recovery: RecoveryInfo?
    /// Drives the launch alert in `LanditApp`.
    var showIntegrityAlert = false

    @ObservationIgnored private var didRunLaunchCheck = false
    nonisolated private static let logger = Logger(subsystem: "com.landit.app", category: "Backup")

    init() {}

    /// The Backups card should highlight restore options.
    var needsAttention: Bool {
        recovery != nil || !(integrityIssues ?? []).isEmpty
    }

    var alertTitle: String {
        recovery != nil ? "Landit started with an empty database" : "Landit found a problem with your data"
    }

    var alertMessage: String {
        if let recovery {
            return "Landit couldn't open your data and started with an empty database. Your original files were kept in \(recovery.directory.lastPathComponent). You can restore a backup from Settings → Backups."
        }
        let first = integrityIssues?.first ?? "unknown problem"
        return "The database check reported: \(first). Restoring the newest good backup from Settings → Backups is recommended."
    }

    /// Runs once per process (extra windows and the onboarding transition
    /// both call it). The probe runs off the main actor.
    func runLaunchCheck(probe: @escaping @Sendable () -> LaunchProbe = DataSafetyMonitor.liveProbe) async {
        guard !didRunLaunchCheck else { return }
        didRunLaunchCheck = true
        let result = await Task.detached { probe() }.value
        recovery = result.recovery
        integrityIssues = result.integrityIssues
        if needsAttention { showIntegrityAlert = true }
    }

    /// Opens (or reuses) the live database, reads the recovery marker and
    /// runs `PRAGMA quick_check`. The full integrity_check runs daily on the
    /// backup copy instead.
    nonisolated static func liveProbe() -> LaunchProbe {
        let database = AppDatabase.shared
        return LaunchProbe(
            recovery: database.recovery,
            integrityIssues: evaluate { try database.quickCheck() }
        )
    }

    /// `["ok"]` → nil; other rows → those rows; a thrown error (corrupt or
    /// not a database) → its description.
    nonisolated static func evaluate(_ check: () throws -> [String]) -> [String]? {
        do {
            let rows = try check()
            let issues = rows.filter { $0 != "ok" }
            if rows.isEmpty { return ["quick_check returned no result"] }
            guard !issues.isEmpty else { return nil }
            logger.error("Database integrity check reported \(issues.count) issues")
            return issues
        } catch {
            logger.error("Integrity check failed: code \((error as NSError).code)")
            return [error.localizedDescription]
        }
    }
}
