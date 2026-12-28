import SwiftUI

@MainActor @Observable
final class HousekeepingViewModel {
    var discoveredCount = 0
    var lowScoreCount = 0
    var oldCount = 0
    var rejectedCount = 0
    var ignoredCount = 0
    var totalCount = 0
    /// Sample rows (KIN-18) across all five marked tables.
    var sampleCount = 0
    var scoreThreshold = 50
    var olderThanDays = 30
    var statusMessage = ""
    var showConfirmation = false
    var pendingAction: HousekeepingAction?
    var hasLoaded = false

    /// True once counts have loaded and there are no jobs or ignored entries
    /// left to clean up. Deliberately ignores `sampleCount`: the sample-data
    /// card renders above the empty state on its own, so counting it here
    /// would bring back the stack of zero-count cards after Clear Everything.
    var isEmpty: Bool {
        hasLoaded && totalCount == 0 && ignoredCount == 0
    }

    /// The "Remove Sample Data" card renders (outside the `isEmpty` branch)
    /// whenever any sample row is left.
    var showsSampleDataCard: Bool {
        sampleCount > 0
    }

    private var store: ApplicationStore?
    private var database: AppDatabase?

    func setup(db: AppDatabase) {
        store = ApplicationStore(database: db)
        database = db
    }

    func loadCounts() async {
        guard let store, let database else { return }
        let threshold = scoreThreshold
        let days = olderThanDays
        await loadCounts {
            HousekeepingCounts(
                discovered: try await store.countForCleanup(.discovered),
                lowScore: try await store.countBelowScore(threshold),
                old: try await store.countOlderThan(days: days),
                rejected: try await store.countForCleanup(.rejected),
                ignored: try await store.countIgnored(),
                total: try await store.count(),
                sample: try await SampleDataSeeder.sampleRowCount(database)
            )
        }
    }

    /// Fetches every count before touching any published property, then
    /// assigns them together. Counts are never zeroed up front, so `isEmpty`
    /// cannot flip to true at a suspension point mid-reload (which would swap
    /// the card stack for the empty state while the user drags the slider).
    /// On failure the previous counts and `hasLoaded` are kept as they were.
    func loadCounts(using fetch: () async throws -> HousekeepingCounts) async {
        do {
            let counts = try await fetch()
            discoveredCount = counts.discovered
            lowScoreCount = counts.lowScore
            oldCount = counts.old
            rejectedCount = counts.rejected
            ignoredCount = counts.ignored
            totalCount = counts.total
            sampleCount = counts.sample
            hasLoaded = true
        } catch {
            statusMessage = "Couldn't load counts: \(error.localizedDescription)"
        }
    }

    func confirmAction(_ action: HousekeepingAction) {
        pendingAction = action
        showConfirmation = true
    }

    func executeAction() async {
        guard let store, let database, let action = pendingAction else { return }
        do {
            switch action {
            case .clearDiscovered:
                statusMessage = Self.jobsMessage(try await store.deleteByStatus(.discovered))
            case .clearLowScores:
                statusMessage = Self.jobsMessage(try await store.deleteBelowScore(scoreThreshold))
            case .clearOld:
                statusMessage = Self.jobsMessage(try await store.deleteOlderThan(days: olderThanDays))
            case .clearRejected:
                statusMessage = Self.jobsMessage(try await store.deleteByStatus(.rejected))
            case .clearIgnored:
                statusMessage = Self.jobsMessage(try await store.clearIgnoreList())
            case .clearAll:
                var removed = try await store.deleteAll()
                let ignoredCleared = try await store.clearIgnoreList()
                if ignoredCleared > 0 { removed += ignoredCleared }
                statusMessage = Self.jobsMessage(removed)
            case .removeSampleData:
                let removed = try await SampleDataSeeder.remove(from: database)
                statusMessage = "Removed sample data (\(removed) items)."
                NotificationCenter.default.post(name: .landitSampleDataRemoved, object: nil)
            }
        } catch {
            statusMessage = "Cleanup failed: \(error.localizedDescription)"
        }
        pendingAction = nil
        await loadCounts()
        Task { try? await Task.sleep(for: .seconds(3)); statusMessage = "" }
    }

    private static func jobsMessage(_ removed: Int) -> String {
        "Removed \(removed) jobs."
    }
}

struct HousekeepingCounts: Equatable {
    var discovered = 0
    var lowScore = 0
    var old = 0
    var rejected = 0
    var ignored = 0
    var total = 0
    var sample = 0
}

enum HousekeepingAction: String {
    case clearDiscovered, clearLowScores, clearOld, clearRejected, clearIgnored, clearAll, removeSampleData

    var title: String {
        switch self {
        case .clearDiscovered: return "Clear Discovered Jobs"
        case .clearLowScores: return "Clear Low-Score Jobs"
        case .clearOld: return "Clear Old Jobs"
        case .clearRejected: return "Clear Rejected Jobs"
        case .clearIgnored: return "Clear Ignore List"
        case .clearAll: return "Clear Everything"
        case .removeSampleData: return "Remove Sample Data"
        }
    }

    var destructiveness: String {
        switch self {
        case .clearAll: return "This cannot be undone. ALL jobs AND the ignore list will be permanently deleted. Next discovery will start completely fresh."
        case .clearIgnored: return "This cannot be undone. Previously ignored jobs will reappear in future discovery runs."
        case .removeSampleData: return "Deletes the sample jobs, contacts, offer, interview session and note. Your own data is untouched."
        default: return "This cannot be undone."
        }
    }
}

struct HousekeepingView: View {
    @State private var viewModel = HousekeepingViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                HStack {
                    Text("Housekeeping")
                        .font(.landitPageTitle)
                        .foregroundStyle(Color.landitTextPrimary)
                    Spacer()
                    if !viewModel.statusMessage.isEmpty {
                        Text(viewModel.statusMessage)
                            .font(.landitSmall)
                            .foregroundStyle(Color.landitGreen)
                    }
                    Text("\(viewModel.totalCount) total jobs")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }

                if viewModel.showsSampleDataCard {
                    sampleDataCard
                }

                if viewModel.isEmpty {
                    EmptyState(
                        icon: "sparkles",
                        title: "Nothing to Clean Up",
                        message: "Cleanup tools unlock once discovery has added jobs to your list.",
                        action: { AppState.shared.selectedSection = .discovery },
                        actionLabel: "Run Discovery"
                    )
                    .frame(maxWidth: .infinity)
                } else {
                    Text("Routine cleanup keeps active applications, manual entries, examples and jobs with notes or reminders. Clear Everything removes all jobs.")
                        .font(.callout).foregroundStyle(Color.landitTextSecondary)
                    // Clear Discovered
                    housekeepingCard(
                        title: "Clear Discovered",
                        description: "Remove unscored jobs from discovery that haven't been matched yet.",
                        count: viewModel.discoveredCount,
                        icon: "sparkle",
                        color: .landitBlue,
                        action: .clearDiscovered
                    )

                    // Clear Low Scores
                    VStack(alignment: .leading, spacing: LanditSpacing.md) {
                        HStack {
                            Image(systemName: "chart.line.downtrend.xyaxis")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.landitYellow)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Clear Low-Score Jobs")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.landitTextPrimary)
                                Text("Remove inactive listings below your score threshold.")
                                    .font(.landitCaption)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            Spacer()
                            Text("\(viewModel.lowScoreCount) jobs")
                                .font(.landitMono)
                                .foregroundStyle(Color.landitTextSecondary)
                        }

                        HStack(spacing: LanditSpacing.md) {
                            Text("Below score:")
                                .font(.landitSmall)
                                .foregroundStyle(Color.landitTextSecondary)
                            Slider(value: Binding(
                                get: { Double(viewModel.scoreThreshold) },
                                set: {
                                    viewModel.scoreThreshold = Int($0)
                                    Task { await viewModel.loadCounts() }
                                }
                            ), in: 10...90, step: 5)
                            Text("\(viewModel.scoreThreshold)")
                                .font(.system(size: 15, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.landitYellow)
                                .frame(width: 30)
                        }

                        Button("Clear \(viewModel.lowScoreCount) Jobs") {
                            viewModel.confirmAction(.clearLowScores)
                        }
                        .buttonStyle(LanditDestructiveButtonStyle())
                        .disabled(viewModel.lowScoreCount == 0)
                    }
                    .landitCard()

                    // Clear Old
                    VStack(alignment: .leading, spacing: LanditSpacing.md) {
                        HStack {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.landitOrange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Clear Old Jobs")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.landitTextPrimary)
                                Text("Remove inactive listings older than the selected age.")
                                    .font(.landitCaption)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            Spacer()
                            Text("\(viewModel.oldCount) jobs")
                                .font(.landitMono)
                                .foregroundStyle(Color.landitTextSecondary)
                        }

                        HStack(spacing: LanditSpacing.md) {
                            Text("Older than:")
                                .font(.landitSmall)
                                .foregroundStyle(Color.landitTextSecondary)
                            Picker("Days", selection: Binding(
                                get: { viewModel.olderThanDays },
                                set: {
                                    viewModel.olderThanDays = $0
                                    Task { await viewModel.loadCounts() }
                                }
                            )) {
                                Text("7 days").tag(7)
                                Text("14 days").tag(14)
                                Text("30 days").tag(30)
                                Text("60 days").tag(60)
                                Text("90 days").tag(90)
                            }
                            .pickerStyle(.segmented)
                        }

                        Button("Clear \(viewModel.oldCount) Jobs") {
                            viewModel.confirmAction(.clearOld)
                        }
                        .buttonStyle(LanditDestructiveButtonStyle())
                        .disabled(viewModel.oldCount == 0)
                    }
                    .landitCard()

                    // Clear Rejected
                    housekeepingCard(
                        title: "Clear Rejected",
                        description: "Remove listings marked as rejected.",
                        count: viewModel.rejectedCount,
                        icon: "xmark.circle",
                        color: .landitRed,
                        action: .clearRejected
                    )

                    // Clear Ignore List
                    housekeepingCard(
                        title: "Clear Ignore List",
                        description: "Reset the ignore list so previously ignored jobs can reappear in discovery.",
                        count: viewModel.ignoredCount,
                        icon: "eye.slash",
                        color: .landitPurple,
                        action: .clearIgnored
                    )

                    // Clear All (danger zone)
                    VStack(alignment: .leading, spacing: LanditSpacing.md) {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.landitRed)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Clear Everything")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.landitRed)
                                Text("Permanently delete ALL \(viewModel.totalCount) jobs + \(viewModel.ignoredCount) ignored entries. Fresh start.")
                                    .font(.landitCaption)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            Spacer()
                        }
                        Button("Delete All \(viewModel.totalCount) Jobs") {
                            viewModel.confirmAction(.clearAll)
                        }
                        .buttonStyle(LanditDestructiveButtonStyle())
                        .disabled(viewModel.totalCount == 0)
                    }
                    .padding(LanditSpacing.lg)
                    .background(Color.landitRed.opacity(0.05))
                    .cornerRadius(LanditRadius.md)
                    .overlay(
                        RoundedRectangle(cornerRadius: LanditRadius.md)
                            .stroke(Color.landitRed.opacity(0.2), lineWidth: 1)
                    )
                }
            }
            .padding(LanditSpacing.xl)
        }
        .background(Color.landitBg)
        .task {
            viewModel.setup(db: AppDatabase.shared)
            await viewModel.loadCounts()
        }
        .alert(
            viewModel.pendingAction?.title ?? "Confirm",
            isPresented: $viewModel.showConfirmation
        ) {
            Button("Cancel", role: .cancel) { viewModel.pendingAction = nil }
            Button("Delete", role: .destructive) {
                Task { await viewModel.executeAction() }
            }
        } message: {
            Text(viewModel.pendingAction?.destructiveness ?? "")
        }
    }

    private var sampleDataCard: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Image(systemName: "shippingbox")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.landitBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove Sample Data")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text(HousekeepingAction.removeSampleData.destructiveness)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                Spacer()
                Text("\(viewModel.sampleCount) items")
                    .font(.landitMono)
                    .foregroundStyle(Color.landitTextSecondary)
            }
            Button("Remove Sample Data") {
                viewModel.confirmAction(.removeSampleData)
            }
            .buttonStyle(LanditDestructiveButtonStyle())
        }
        .landitCard()
    }

    private func housekeepingCard(title: String, description: String, count: Int, icon: String, color: Color, action: HousekeepingAction) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text(description)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                Spacer()
                Text("\(count) jobs")
                    .font(.landitMono)
                    .foregroundStyle(Color.landitTextSecondary)
            }
            Button("Clear \(count) Jobs") {
                viewModel.confirmAction(action)
            }
            .buttonStyle(LanditDestructiveButtonStyle())
            .disabled(count == 0)
        }
        .landitCard()
    }
}

// MARK: - Destructive Button Style

struct LanditDestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.vertical, LanditSpacing.sm)
            .background(isEnabled ? Color.landitRed : Color.landitTextSecondary)
            .cornerRadius(LanditRadius.sm)
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            .contentShape(Rectangle())
    }
}
