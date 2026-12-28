import AppKit
import SwiftUI

// MARK: - State

enum BackupRowStatus: Equatable {
    case unchecked
    case checking
    case valid(needsUpgrade: Bool)
    case invalid(String)
}

/// Plain state for the Backups card so previews never touch the database.
struct DataBackupSectionState {
    var backups: [BackupInfo] = []
    var status: [String: BackupRowStatus] = [:]
    var selectedID: String?
    var isLoading = false
    var isBackingUp = false
    var lastBackupAt: Date?
    var lastBackupError: String?
    var integrityIssues: [String]?
    var recovery: RecoveryInfo?
    var busyReason: String?
    var restoreError: String?
    var completionMessage: String?
    var isRestoring = false

    var selected: BackupInfo? { backups.first { $0.id == selectedID } }

    var selectedStatus: BackupRowStatus {
        guard let selectedID else { return .unchecked }
        return status[selectedID] ?? .unchecked
    }

    /// Why the Restore button is disabled, or nil when it can be used.
    var restoreDisabledReason: String? {
        if let busyReason { return busyReason }
        guard selected != nil else { return "Select a backup to restore" }
        switch selectedStatus {
        case .valid: return nil
        case .invalid(let reason): return "This backup can't be restored: \(reason)"
        case .checking, .unchecked: return "Checking the backup…"
        }
    }
}

struct DataBackupSectionActions {
    var backUpNow: () -> Void = {}
    var select: (BackupInfo) -> Void = { _ in }
    var restore: (BackupInfo) -> Void = { _ in }
    var revealInFinder: () -> Void = {}
}

// MARK: - Live model

/// Singleton so state survives navigation (CLAUDE.md: persistent view models).
@MainActor @Observable
final class DataBackupSettingsModel {
    static let shared = DataBackupSettingsModel()

    var backups: [BackupInfo] = []
    var status: [String: BackupRowStatus] = [:]
    var selectedID: String?
    var isLoading = false
    var isBackingUp = false
    var lastActionError: String?

    private init() {}

    func state() -> DataBackupSectionState {
        let defaults = UserDefaults.standard
        let monitor = DataSafetyMonitor.shared
        let coordinator = RestoreCoordinator.shared
        return DataBackupSectionState(
            backups: backups,
            status: status,
            selectedID: selectedID,
            isLoading: isLoading,
            isBackingUp: isBackingUp,
            lastBackupAt: defaults.object(forKey: UserDefaultsKey.lastDatabaseBackupAt) as? Date,
            lastBackupError: lastActionError ?? defaults.string(forKey: UserDefaultsKey.lastDatabaseBackupError),
            integrityIssues: monitor.integrityIssues,
            recovery: monitor.recovery,
            busyReason: coordinator.busyReason,
            restoreError: coordinator.lastError,
            completionMessage: coordinator.completionMessage,
            isRestoring: coordinator.isRestoring
        )
    }

    /// Newest backups checked when auto-selecting after a failed launch
    /// check. Each check is a full integrity_check plus a forward migration
    /// on a staging copy, so the scan is capped; older backups are still
    /// checked when the user picks one.
    static let autoSelectLimit = 3

    func reload(autoSelect: Bool = true) async {
        isLoading = true
        do {
            backups = try await DatabaseBackupManager.live().listBackups()
            status = status.filter { key, _ in backups.contains { $0.id == key } }
            if let selectedID, !backups.contains(where: { $0.id == selectedID }) {
                self.selectedID = nil
            }
        } catch {
            isLoading = false
            lastActionError = "Couldn't list backups: \(error.localizedDescription)"
            return
        }
        isLoading = false
        // After a failed launch check, pre-select the newest good backup.
        // Rows show their own spinner while each one is checked.
        if autoSelect, selectedID == nil, DataSafetyMonitor.shared.needsAttention {
            await selectNewestValid()
        }
    }

    func select(_ backup: BackupInfo) {
        selectedID = backup.id
        Task { await validate(backup) }
    }

    @discardableResult
    private func validate(_ backup: BackupInfo) async -> Bool {
        if case .valid = status[backup.id] { return true }
        status[backup.id] = .checking
        do {
            let result = try await DatabaseBackupManager.live().validate(backup)
            status[backup.id] = .valid(needsUpgrade: result.needsMigration)
            return true
        } catch {
            status[backup.id] = .invalid(error.localizedDescription)
            return false
        }
    }

    private func selectNewestValid() async {
        // Each validate() takes the FIFO BackupGate separately, so a
        // scheduled or manual backup queued meanwhile waits for at most one
        // validation, not the whole scan.
        for backup in backups.prefix(Self.autoSelectLimit) {
            guard selectedID == nil else { return }
            if await validate(backup) {
                selectedID = backup.id
                return
            }
        }
    }

    func backUpNow() async {
        guard !isBackingUp else { return }
        isBackingUp = true
        defer { isBackingUp = false }
        do {
            let info = try await DatabaseBackupManager.live().createBackup(kind: .manual)
            lastActionError = nil
            ToastManager.shared.show("Backup saved", style: .success)
            await reload(autoSelect: false)
            selectedID = info.id
            status[info.id] = .valid(needsUpgrade: false)
        } catch {
            lastActionError = "Backup failed: \(error.localizedDescription)"
            ToastManager.shared.show("Backup failed", style: .error)
        }
    }

    func restore(_ backup: BackupInfo) async {
        await RestoreCoordinator.shared.restore(backup)
        await reload()
    }

    func revealInFinder() {
        guard let url = try? AppDatabase.backupsDirectoryURL() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - Live section

struct DataBackupSettingsSection: View {
    @Bindable private var model = DataBackupSettingsModel.shared

    var body: some View {
        DataBackupSectionContent(
            state: model.state(),
            actions: DataBackupSectionActions(
                backUpNow: { Task { await model.backUpNow() } },
                select: { model.select($0) },
                restore: { backup in Task { await model.restore(backup) } },
                revealInFinder: { model.revealInFinder() }
            )
        )
        .task { await model.reload() }
    }
}

// MARK: - Content

struct DataBackupSectionContent: View {
    let state: DataBackupSectionState
    let actions: DataBackupSectionActions
    @State private var pendingRestore: BackupInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            header
            if let integrityText = integrityBannerText {
                banner(text: integrityText, icon: "exclamationmark.octagon.fill", color: .landitRed)
            }
            if let message = state.completionMessage {
                banner(text: message, icon: "checkmark.circle.fill", color: .landitGreen)
            }
            if let error = state.restoreError {
                banner(text: error, icon: "exclamationmark.triangle.fill", color: .landitRed)
            }
            lastBackupLine
            Divider().background(Color.landitBorder)
            backupList
            footer
        }
        .landitCard()
        .confirmationDialog(
            "Restore this backup?",
            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
            titleVisibility: .visible,
            presenting: pendingRestore
        ) { backup in
            Button("Restore and Quit", role: .destructive) { actions.restore(backup) }
            Button("Cancel", role: .cancel) {}
        } message: { backup in
            Text("This replaces all current Landit data with the backup from \(Self.dateText(backup.date)). A safety backup of your current data is made first. Files in documents/recordings are not changed. Landit will quit when done.")
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            Image(systemName: "externaldrive.fill.badge.timemachine")
                .font(.system(size: 22))
                .foregroundStyle(Color.landitBlue)
            VStack(alignment: .leading, spacing: 2) {
                Text("Backups")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Text("Landit backs up its database once a day and keeps the last 7. Backups stay on this Mac. Documents, resumes and recordings are not included.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(action: actions.backUpNow) {
                if state.isBackingUp {
                    HStack(spacing: LanditSpacing.sm) {
                        ProgressView().controlSize(.small)
                        Text("Backing up…")
                    }
                } else {
                    Label("Back Up Now", systemImage: "arrow.clockwise.icloud")
                }
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .disabled(state.isBackingUp || state.isRestoring)
        }
    }

    private var integrityBannerText: String? {
        if let recovery = state.recovery {
            return "Landit couldn't open your data and started with an empty database. Your original files were kept in \(recovery.directory.lastPathComponent). Restore a backup below."
        }
        if let issues = state.integrityIssues, !issues.isEmpty {
            return "Landit's database check found a problem: \(issues.first ?? "unknown"). Restoring the newest good backup is recommended."
        }
        return nil
    }

    @ViewBuilder
    private var lastBackupLine: some View {
        HStack(spacing: LanditSpacing.xs) {
            if let error = state.lastBackupError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.landitYellow)
                Text(error)
                    .foregroundStyle(Color.landitTextSecondary)
            } else if let last = state.lastBackupAt {
                Image(systemName: "clock")
                    .foregroundStyle(Color.landitTextTertiary)
                Text("Last automatic backup \(last.formatted(.relative(presentation: .named)))")
                    .foregroundStyle(Color.landitTextSecondary)
            } else {
                Image(systemName: "clock")
                    .foregroundStyle(Color.landitTextTertiary)
                Text("No automatic backup yet. The first one runs shortly after launch.")
                    .foregroundStyle(Color.landitTextSecondary)
            }
        }
        .font(.landitCaption)
    }

    @ViewBuilder
    private var backupList: some View {
        if state.isLoading && state.backups.isEmpty {
            ProgressView().controlSize(.small)
        } else if state.backups.isEmpty {
            Text("No backups yet.")
                .font(.landitBody)
                .foregroundStyle(Color.landitTextTertiary)
        } else {
            VStack(spacing: 2) {
                ForEach(state.backups) { backup in
                    row(backup)
                }
            }
        }
    }

    private func row(_ backup: BackupInfo) -> some View {
        let isSelected = backup.id == state.selectedID
        let status = state.status[backup.id] ?? .unchecked
        return HStack(spacing: LanditSpacing.sm) {
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isSelected ? Color.landitBlue : Color.landitTextTertiary)
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.dateText(backup.date))
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextPrimary)
                Text("\(backup.kind.displayName) · \(ByteCountFormatter.string(fromByteCount: backup.sizeBytes, countStyle: .file))")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
            Spacer()
            statusView(status)
        }
        .padding(.vertical, LanditSpacing.xs)
        .padding(.horizontal, LanditSpacing.sm)
        .background(isSelected ? Color.landitBlue.opacity(0.08) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
        .contentShape(Rectangle())
        .onTapGesture { actions.select(backup) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(backup.kind.displayName) backup from \(Self.dateText(backup.date))")
    }

    @ViewBuilder
    private func statusView(_ status: BackupRowStatus) -> some View {
        switch status {
        case .unchecked:
            EmptyView()
        case .checking:
            ProgressView().controlSize(.mini)
        case .valid(let needsUpgrade):
            Label(needsUpgrade ? "OK · older format" : "OK", systemImage: "checkmark.seal.fill")
                .font(.landitCaption)
                .foregroundStyle(Color.landitGreen)
        case .invalid(let reason):
            Label("Invalid", systemImage: "xmark.octagon.fill")
                .font(.landitCaption)
                .foregroundStyle(Color.landitRed)
                .help(reason)
        }
    }

    private var footer: some View {
        HStack(spacing: LanditSpacing.md) {
            Button {
                pendingRestore = state.selected
            } label: {
                Label("Restore…", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(LanditSecondaryButtonStyle(color: .landitRed))
            .disabled(state.restoreDisabledReason != nil)
            .help(state.restoreDisabledReason ?? "Replace current data with the selected backup")

            Button(action: actions.revealInFinder) {
                Label("Show in Finder", systemImage: "folder")
            }
            .buttonStyle(LanditGhostButtonStyle())

            Spacer()

            // Disabled buttons don't show tooltips on macOS; say why inline.
            if let reason = state.restoreDisabledReason, !state.backups.isEmpty {
                Text(reason)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
    }

    private func banner(text: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(color)
            Text(text)
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(LanditSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
    }

    static func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}

// MARK: - Previews

#if DEBUG
private enum BackupPreviewData {
    static func backup(_ kind: BackupKind, daysAgo: Int, size: Int64 = 3_400_000) -> BackupInfo {
        let date = Date().addingTimeInterval(TimeInterval(-daysAgo * 86_400))
        let stamp = BackupInfo.makeFormatter().string(from: date)
        let url = URL(fileURLWithPath: "/tmp/landit-\(kind.rawValue)-\(stamp).sqlite")
        return BackupInfo.parse(url: url, sizeBytes: size)!
    }

    static let populated: [BackupInfo] = [
        backup(.manual, daysAgo: 0),
        backup(.scheduled, daysAgo: 1),
        backup(.preRestore, daysAgo: 2),
        backup(.scheduled, daysAgo: 3),
        backup(.preMigration, daysAgo: 9),
    ]

    static func state(_ edit: (inout DataBackupSectionState) -> Void = { _ in }) -> DataBackupSectionState {
        var state = DataBackupSectionState(backups: populated, lastBackupAt: Date().addingTimeInterval(-3600 * 5))
        state.status = [populated[0].id: .valid(needsUpgrade: false), populated[4].id: .valid(needsUpgrade: true)]
        state.selectedID = populated[0].id
        edit(&state)
        return state
    }
}

@MainActor
private func backupPreview(_ state: DataBackupSectionState) -> some View {
    DataBackupSectionContent(state: state, actions: DataBackupSectionActions())
        .padding()
        .frame(width: 640)
        .background(Color.landitBg)
}

#Preview("Empty") {
    backupPreview(DataBackupSectionState())
}

#Preview("Populated") {
    backupPreview(BackupPreviewData.state())
}

#Preview("Invalid row") {
    backupPreview(BackupPreviewData.state {
        $0.selectedID = BackupPreviewData.populated[3].id
        $0.status[BackupPreviewData.populated[3].id] = .invalid("This backup is damaged or not a database")
    })
}

#Preview("Last backup failed") {
    backupPreview(BackupPreviewData.state {
        $0.lastBackupError = "Not enough disk space for a backup (needs 12 MB, 3 MB available)"
    })
}

#Preview("Integrity issues") {
    backupPreview(BackupPreviewData.state {
        $0.integrityIssues = ["*** in database main *** Page 12: btreeInitPage() returns error code 11"]
    })
}

#Preview("Busy: discovery") {
    backupPreview(BackupPreviewData.state { $0.busyReason = "Discovery is running" })
}

#Preview("Busy: import") {
    backupPreview(BackupPreviewData.state { $0.busyReason = "An import is running" })
}

#Preview("Busy: scoring") {
    backupPreview(BackupPreviewData.state { $0.busyReason = "AI scoring is running" })
}

#Preview("Busy: Assist Apply") {
    backupPreview(BackupPreviewData.state { $0.busyReason = "Close the Assist Apply window first" })
}
#endif
