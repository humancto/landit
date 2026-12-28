import AppKit
import SwiftUI

// MARK: - Live model

/// Singleton so a loaded report survives navigation (CLAUDE.md: persistent view models).
/// Never touches the Keychain: provider names come from configured-provider metadata.
@MainActor @Observable
final class DiagnosticsSettingsModel {
    static let shared = DiagnosticsSettingsModel()

    private(set) var report: DiagnosticsReport?
    /// Redacted copy of `report`; the only text shown or copied.
    private(set) var redactedText = ""
    private(set) var isLoading = false
    var showLog = false

    private let collector: DiagnosticsCollector

    private init(collector: DiagnosticsCollector = .live()) {
        self.collector = collector
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let router = AIProviderRouter.shared
        let localInUse = AIProvider.localProviders.filter { router.hasExplicitLocalRouting($0) }
        let providers = DiagnosticsCollector.providerNames(localProvidersInUse: localInUse)
        let collector = self.collector
        // Directory scans and OSLogStore enumeration are slow; keep them off main.
        let result = await Task.detached(priority: .userInitiated) {
            let report = collector.collect(providers: providers)
            return (report, report.redactedText())
        }.value
        report = result.0
        redactedText = result.1
    }

    func copyToPasteboard() {
        guard !redactedText.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(redactedText, forType: .string)
        ToastManager.shared.show("Diagnostics copied (secrets redacted)", style: .success)
    }

    func reportIssue() {
        guard let url = DiagnosticsIssueLink.url else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - View

struct DiagnosticsSettingsSection: View {
    @Bindable private var model = DiagnosticsSettingsModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            header

            HStack(alignment: .top, spacing: LanditSpacing.sm) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.landitBlue)
                Text("Report an issue opens an email draft without diagnostics. Review copied diagnostics for personal details before sharing.")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let report = model.report {
                systemInfo(report)
                crashList(report)
                logViewer(report)
            } else if model.isLoading {
                ProgressView().controlSize(.small)
            }
        }
        .landitCard()
        .task { await model.refresh() }
    }

    private var header: some View {
        HStack {
            Text("Diagnostics")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
            Button {
                Task { await model.refresh() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(LanditGhostButtonStyle())
            .disabled(model.isLoading)

            Button {
                model.copyToPasteboard()
            } label: {
                Label("Copy diagnostics", systemImage: "doc.on.doc")
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .disabled(model.redactedText.isEmpty)

            Button {
                model.reportIssue()
            } label: {
                Label("Report an issue", systemImage: "exclamationmark.bubble")
            }
            .buttonStyle(LanditPrimaryButtonStyle())
        }
    }

    private func systemInfo(_ report: DiagnosticsReport) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            infoRow("Landit", "\(report.appVersion) (\(report.appBuild))")
            infoRow("macOS", report.osVersion)
            infoRow("AI providers", report.providers.isEmpty ? "None configured" : report.providers.joined(separator: ", "))
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.sm) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.landitTextSecondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .foregroundStyle(Color.landitTextPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func crashList(_ report: DiagnosticsReport) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text("Recent crash reports")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.landitTextPrimary)
            if report.crashReports.isEmpty {
                Text("No Landit crash reports found in ~/Library/Logs/DiagnosticReports.")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            } else {
                ForEach(report.crashReports) { crash in
                    HStack(alignment: .top, spacing: LanditSpacing.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.landitOrange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(crash.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Unknown date")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.landitTextPrimary)
                            Text(DiagnosticsRedactor.redact(crash.exceptionSummary))
                                .font(.landitMono)
                                .foregroundStyle(Color.landitTextSecondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func logViewer(_ report: DiagnosticsReport) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: model.showLog ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.landitTextTertiary)
                Text("Diagnostics block, including this session's log (\(report.logLines.count) lines)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) { model.showLog.toggle() }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(model.showLog ? "Hide diagnostics block" : "Show diagnostics block")

            if model.showLog {
                ScrollView {
                    Text(model.redactedText)
                        .font(.landitMono)
                        .foregroundStyle(Color.landitTextSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(LanditSpacing.sm)
                }
                .frame(height: 220)
                .background(Color.landitBg.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
            }
        }
    }
}
