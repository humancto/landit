import Foundation
import OSLog

/// Everything shown in Settings → Diagnostics, before redaction.
struct DiagnosticsReport: Sendable, Equatable {
    var generatedAt: Date
    var appVersion: String
    var appBuild: String
    var osVersion: String
    var providers: [String]
    var crashReports: [CrashReportSummary]
    var logLines: [String]

    /// Build the report in memory before redacting it for display and copying.
    func render() -> String {
        var lines: [String] = []
        lines.append("## Landit diagnostics")
        lines.append("Generated: \(DiagnosticsReport.iso(generatedAt))")
        lines.append("App: \(appVersion) (\(appBuild))")
        lines.append("macOS: \(osVersion)")
        lines.append("AI providers: \(providers.isEmpty ? "none configured" : providers.joined(separator: ", "))")
        lines.append("")
        lines.append("### Recent crash reports (\(crashReports.count))")
        if crashReports.isEmpty {
            lines.append("None found.")
        } else {
            for report in crashReports {
                let date = report.date.map(DiagnosticsReport.iso) ?? "unknown date"
                let version = report.appVersion.map { " v\($0)" } ?? ""
                lines.append("- \(date)\(version): \(report.exceptionSummary) [\(report.fileName)]")
            }
        }
        lines.append("")
        lines.append("### Log (this session, last \(logLines.count) lines)")
        lines.append(contentsOf: logLines.isEmpty ? ["No log entries."] : logLines)
        return lines.joined(separator: "\n")
    }

    /// Redact before copying to the pasteboard.
    func redactedText(homeDirectory: String = NSHomeDirectory()) -> String {
        DiagnosticsRedactor.redact(render(), homeDirectory: homeDirectory)
    }

    static func iso(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}

/// Gathers diagnostics from local sources only. It has no Keychain
/// dependency by design: provider names come from UserDefaults metadata that
/// records which providers have a saved key, never the key itself.
struct DiagnosticsCollector: Sendable {
    var appVersion: String
    var appBuild: String
    var osVersion: String
    var crashDirectory: URL
    var crashLimit = 5
    var logLineLimit = 200
    var readLogLines: @Sendable (Int) -> [String]
    var now: @Sendable () -> Date = { Date() }

    static func live(bundle: Bundle = .main) -> DiagnosticsCollector {
        let info = bundle.infoDictionary ?? [:]
        return DiagnosticsCollector(
            appVersion: info["CFBundleShortVersionString"] as? String ?? "dev",
            appBuild: info["CFBundleVersion"] as? String ?? "dev",
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            crashDirectory: CrashReportParser.defaultDirectory,
            readLogLines: { DiagnosticsLogReader.recentLines(limit: $0) }
        )
    }

    /// Display names of configured providers. Cloud providers come from the
    /// configured-provider metadata in `defaults`; local providers are listed
    /// when features are explicitly routed to them.
    static func providerNames(defaults: UserDefaults = .standard,
                              localProvidersInUse: [AIProvider] = []) -> [String] {
        let cloud = KeychainService.configuredProviders(defaults: defaults)
        let local = AIProvider.localProviders.filter { localProvidersInUse.contains($0) }
        return (cloud + local).map(\.displayName)
    }

    /// Reads crash reports and logs; call off the main actor.
    func collect(providers: [String]) -> DiagnosticsReport {
        DiagnosticsReport(
            generatedAt: now(),
            appVersion: appVersion,
            appBuild: appBuild,
            osVersion: osVersion,
            providers: providers,
            crashReports: CrashReportParser.recentReports(in: crashDirectory, limit: crashLimit),
            logLines: readLogLines(logLineLimit)
        )
    }
}

/// Reads the app's own unified-log entries for the current launch.
/// `OSLogStore(scope: .currentProcessIdentifier)` needs no entitlement; logs
/// from earlier launches are not visible (crash reports cover those).
enum DiagnosticsLogReader {
    static let subsystem = "com.landit.app"

    static func recentLines(limit: Int) -> [String] {
        guard limit > 0,
              let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return [] }
        let predicate = NSPredicate(format: "subsystem == %@", subsystem)
        guard let entries = try? store.getEntries(matching: predicate) else { return [] }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"

        var ring: [String] = []
        ring.reserveCapacity(limit)
        for case let entry as OSLogEntryLog in entries {
            let line = "\(formatter.string(from: entry.date)) [\(entry.category)] \(levelName(entry.level)): \(entry.composedMessage)"
            if ring.count == limit { ring.removeFirst() }
            ring.append(line)
        }
        return ring
    }

    private static func levelName(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        default: "log"
        }
    }
}

/// The support draft has a fixed subject and no diagnostics or user data.
enum DiagnosticsIssueLink {
    static let url = URL(string: "mailto:support@humancto.com?subject=Landit%20support")
}
