import SwiftUI
import AppKit

@MainActor @Observable
final class FollowUpsViewModel {
    var overdueApps: [Application] = []
    var ghostedApps: [Application] = []
    var isLoading = false
    var errorMessage: String?

    // Draft sheet state
    var draftApp: Application?
    var isDraftPresented = false

    // Pending confirmation banner state
    var pendingAttempt: FollowUpAttempt?
    var confirmationFeedback: String?  // transient success/info message

    private var followUpManager: FollowUpManager?
    private var ghostDetector: GhostDetector?
    private(set) var attemptStore: FollowUpAttemptStore?
    private var store: ApplicationStore?

    func setup(store: ApplicationStore) {
        self.store = store
        self.followUpManager = FollowUpManager(store: store)
        self.ghostDetector = GhostDetector(store: store)
        self.attemptStore = FollowUpAttemptStore(database: store.database)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        // Self-healing: each fetch is independent, one failure doesn't kill the others.
        do {
            overdueApps = try await followUpManager?.getOverdue(includeSample: false) ?? []
        } catch {
            overdueApps = []
            errorMessage = "Couldn’t load overdue reminders."
            ToastManager.shared.show("Couldn't load overdue follow-ups", style: .error)
        }

        do {
            ghostedApps = try await ghostDetector?.detectGhosts(includeSample: false) ?? []
        } catch {
            ghostedApps = []
            errorMessage = "Couldn’t check every follow-up. Some results may be missing."
            ToastManager.shared.show("Couldn't check for ghosted applications", style: .error)
        }

        // Load any still-pending attempt so the banner shows on next load.
        if let attemptStore {
            pendingAttempt = await attemptStore.pendingConfirmation()
        }
    }

    func dismissFollowUp(_ id: String) async {
        do {
            try await followUpManager?.dismiss(applicationId: id)
        } catch {
            ToastManager.shared.show("Couldn't dismiss follow-up", style: .error)
        }
        await load()
    }

    func incrementFollowUp(_ id: String) async {
        do {
            try await followUpManager?.incrementFollowUp(applicationId: id)
        } catch {
            ToastManager.shared.show("Couldn't mark follow-up as done", style: .error)
        }
        await load()
    }

    // MARK: - Draft flow

    func startDraft(for app: Application) {
        draftApp = app
        isDraftPresented = true
    }

    func didOpenInGmail(attemptId: String) async {
        // The sheet already called markOpened; we just need to remember the
        // pending attempt so the banner shows up after the user comes back.
        if let attemptStore {
            pendingAttempt = await attemptStore.fetch(id: attemptId)
        }
    }

    // MARK: - Confirmation banner actions

    func confirmPendingSent() async {
        guard let pending = pendingAttempt, let attemptStore else { return }
        await attemptStore.markSent(id: pending.id)

        // Advance followUpDate + bump count on the application so it
        // leaves the overdue list naturally. Self-healing: a failure here
        // doesn't corrupt the attempt record.
        do {
            try await followUpManager?.incrementFollowUp(applicationId: pending.applicationId)
        } catch {
            ToastManager.shared.show("Follow-up logged, but couldn't update the counter", style: .warning)
        }

        pendingAttempt = nil
        confirmationFeedback = "Nice — logged as sent."
        await load()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            await MainActor.run { self?.confirmationFeedback = nil }
        }
    }

    func dismissPendingConfirmation() async {
        guard let pending = pendingAttempt, let attemptStore else { return }
        await attemptStore.markDiscarded(id: pending.id)
        pendingAttempt = nil
    }

    func snoozePendingConfirmation() {
        // Just hide the banner; attempt stays in .opened/.drafted state
        // and will resurface next time the view loads.
        pendingAttempt = nil
    }
}

struct FollowUpsView: View {
    @State private var viewModel = FollowUpsViewModel()
    let store: ApplicationStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                Text("Follow-ups & Alerts")
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)

                if let pending = viewModel.pendingAttempt {
                    confirmationBanner(pending)
                }

                if let feedback = viewModel.confirmationFeedback {
                    successToast(feedback)
                }

                if let error = viewModel.errorMessage {
                    InlineErrorBanner(message: error, retryAction: { await viewModel.load() })
                }
                if viewModel.isLoading {
                    VStack(spacing: 0) {
                        ForEach(0..<5, id: \.self) { _ in SkeletonRowView() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if viewModel.errorMessage == nil && viewModel.overdueApps.isEmpty && viewModel.ghostedApps.isEmpty {
                    IllustratedEmptyState(
                        mascot: CatMascot(size: 120),
                        title: "All Clear",
                        message: "Follow-up reminders appear here once you move jobs to Applied in your pipeline.",
                        action: { AppState.shared.selectedSection = .pipeline },
                        actionLabel: "Open Pipeline"
                    )
                    .frame(maxWidth: .infinity)
                } else {
                    if !viewModel.overdueApps.isEmpty {
                        alertSection(
                            title: "Overdue Follow-ups",
                            icon: "bell.badge",
                            color: .landitYellow,
                            apps: viewModel.overdueApps,
                            showFollowUpActions: true
                        )
                    }

                    if !viewModel.ghostedApps.isEmpty {
                        alertSection(
                            title: "Possible Ghosts",
                            icon: "eye.slash",
                            color: .landitRed,
                            apps: viewModel.ghostedApps,
                            showFollowUpActions: false
                        )
                    }
                }
            }
            .padding(LanditSpacing.xl)
        }
        .background(Color.landitBg)
        .task {
            viewModel.setup(store: store)
            await viewModel.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // When the user comes back from Gmail, refresh so the banner shows.
            Task { await viewModel.load() }
        }
        .sheet(isPresented: $viewModel.isDraftPresented) {
            if let app = viewModel.draftApp, let attemptStore = viewModel.attemptStore {
                FollowUpDraftSheet(
                    application: app,
                    attemptStore: attemptStore,
                    onOpened: { attemptId in
                        Task { await viewModel.didOpenInGmail(attemptId: attemptId) }
                    }
                )
            }
        }
    }

    // MARK: - Banners

    private func confirmationBanner(_ pending: FollowUpAttempt) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "paperplane.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.landitOrange, Color.landitRed],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Did you send your follow-up?")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("\(pending.role) at \(pending.company) — drafted just now")
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                Spacer()
            }

            HStack(spacing: LanditSpacing.sm) {
                Button {
                    Task { await viewModel.confirmPendingSent() }
                } label: {
                    Label("Yes, sent", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.actionInk)
                        .padding(.horizontal, LanditSpacing.md)
                        .padding(.vertical, LanditSpacing.xs)
                        .background(Color.landitGreen)
                        .cornerRadius(LanditRadius.sm)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                Button {
                    viewModel.snoozePendingConfirmation()
                } label: {
                    Text("Not yet")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitTextSecondary)
                        .padding(.horizontal, LanditSpacing.md)
                        .padding(.vertical, LanditSpacing.xs)
                        .background(Color.landitCard)
                        .cornerRadius(LanditRadius.sm)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                Button {
                    Task { await viewModel.dismissPendingConfirmation() }
                } label: {
                    Text("Discard draft")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitTextSecondary)
                        .padding(.horizontal, LanditSpacing.md)
                        .padding(.vertical, LanditSpacing.xs)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                Spacer()
            }
        }
        .padding(LanditSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .fill(Color.landitCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(
                    LinearGradient(
                        colors: [Color.landitOrange.opacity(0.6), Color.landitRed.opacity(0.3)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 1
                )
        )
    }

    private func successToast(_ message: String) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.landitGreen)
            Text(message)
                .font(.landitSmall)
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
        }
        .padding(LanditSpacing.sm)
        .background(Color.landitGreen.opacity(0.12))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(Color.landitGreen.opacity(0.4), lineWidth: 1)
        )
        .cornerRadius(LanditRadius.sm)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.landitYellow)
            Text(message)
                .font(.landitSmall)
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
        }
        .padding(LanditSpacing.sm)
        .background(Color.landitYellow.opacity(0.12))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(Color.landitYellow.opacity(0.4), lineWidth: 1)
        )
        .cornerRadius(LanditRadius.sm)
    }

    // MARK: - Sections

    private func alertSection(title: String, icon: String, color: Color, apps: [Application], showFollowUpActions: Bool) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(title)
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Text("(\(apps.count))")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
            }

            ForEach(apps) { app in
                appRow(app, color: color, showFollowUpActions: showFollowUpActions)
            }
        }
        .landitCard()
    }

    private func appRow(_ app: Application, color: Color, showFollowUpActions: Bool) -> some View {
        HStack(spacing: LanditSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(app.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Text(app.company)
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextSecondary)
                if let date = app.followUpDate {
                    Text("Due: \(date.prefix(10))")
                        .font(.landitCaption)
                        .foregroundStyle(color)
                } else if let applied = app.appliedAt {
                    Text("Applied: \(applied.prefix(10))")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }

            Spacer()

            if app.followUpCount > 0 {
                Text("\(app.followUpCount) follow-up\(app.followUpCount == 1 ? "" : "s")")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
            }

            Button {
                viewModel.startDraft(for: app)
            } label: {
                Label("Draft follow-up", systemImage: "paperplane.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.actionInk)
                    .padding(.horizontal, LanditSpacing.md)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(
                            colors: [Color.landitOrange, Color.landitRed],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(LanditRadius.sm)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())

            if showFollowUpActions {
                Button {
                    Task { await viewModel.incrementFollowUp(app.id) }
                } label: {
                    Label("Done", systemImage: "checkmark.circle")
                        .font(.landitCaption)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .foregroundStyle(Color.landitGreen)

                Button {
                    Task { await viewModel.dismissFollowUp(app.id) }
                } label: {
                    Label("Dismiss", systemImage: "xmark.circle")
                        .font(.landitCaption)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .foregroundStyle(Color.landitTextSecondary)
            }
        }
        .padding(LanditSpacing.md)
        .background(Color.landitCard)
        .cornerRadius(LanditRadius.sm)
    }
}
