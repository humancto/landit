import SwiftUI
import GRDB

@MainActor @Observable
final class PipelineViewModel {
    var columns: [ApplicationStatus: [Application]] = [:]
    var isLoading = true
    var loadError: String?
    var showListView = false

    private var store: ApplicationStore?
    private var observationTask: Task<Void, Never>?

    func setup(store: ApplicationStore) {
        self.store = store
    }

    /// True when every pipeline column is empty (no matched, applied,
    /// interviewing, or offer applications).
    var isBoardEmpty: Bool {
        columns.values.allSatisfy { $0.isEmpty }
    }

    func startObserving() {
        observationTask?.cancel()
        guard let store else { return }
        let statuses: [ApplicationStatus] = [.matched, .applied, .interviewing, .offer]
        let observation = ValueObservation.tracking { db -> [ApplicationStatus: [Application]] in
            var columns: [ApplicationStatus: [Application]] = [:]
            for status in statuses {
                columns[status] = try Application
                    .filter(Column("status") == status.rawValue)
                    .order(sql: "isSample ASC, COALESCE(lastActivity, discoveredAt) DESC, rowid DESC")
                    .fetchAll(db)
            }
            return columns
        }
        observationTask = Task {
            do {
                for try await result in observation.values(in: store.database.dbWriter) {
                    guard !Task.isCancelled else { return }
                    self.columns = result
                    self.isLoading = false
                    self.loadError = nil
                }
            } catch {
                if !(error is CancellationError) {
                    self.loadError = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    func stopObserving() {
        observationTask?.cancel()
        observationTask = nil
    }

    func move(_ app: Application, to next: ApplicationStatus) async {
        guard let store else { return }
        let current = ApplicationStatus(rawValue: app.status) ?? .discovered
        guard current.canTransition(to: next) else { return }
        do {
            try await store.updateStatus(id: app.id, status: next)
        } catch {
            ToastManager.shared.show("Couldn't move application to next stage", style: .error)
            return
        }
    }
}

struct PipelineView: View {
    @State private var viewModel = PipelineViewModel()
    let store: ApplicationStore
    @State private var adding = false

    private let kanbanStatuses: [ApplicationStatus] = [.matched, .applied, .interviewing, .offer]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(Color.landitBorder)
            if viewModel.isLoading {
                VStack(spacing: LanditSpacing.md) {
                    HStack(spacing: LanditSpacing.md) {
                        ForEach(0..<4, id: \.self) { _ in SkeletonCardView() }
                    }
                }
                .padding(LanditSpacing.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let loadError = viewModel.loadError {
                GracefulErrorView(
                    message: "We couldn't load your pipeline right now",
                    details: loadError,
                    retryAction: { viewModel.startObserving() }
                )
            } else if viewModel.isBoardEmpty {
                EmptyState(
                    icon: "rectangle.split.3x1",
                    title: "Your Pipeline Is Empty",
                    message: "Shortlist a job or add one you found elsewhere.",
                    action: { AppState.shared.selectedSection = .jobs },
                    actionLabel: "Browse Jobs"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.showListView {
                listLayout
            } else {
                kanbanLayout
            }
        }
        .background(Color.landitBg)
        .task {
            viewModel.setup(store: store)
            viewModel.startObserving()
        }
        .sheet(isPresented: $adding) {
            AddJobSheet(store: store) { AppState.shared.showJobs(id: $0) }
        }
        .onDisappear {
            viewModel.stopObserving()
        }
    }

    private var header: some View {
        HStack {
            Text("Pipeline")
                .font(.landitPageTitle)
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
            Button { adding = true } label: { Label("Add job", systemImage: "plus") }
                .buttonStyle(LanditSecondaryButtonStyle(color: .routeAccent))
            Picker("View", selection: $viewModel.showListView) {
                Image(systemName: "rectangle.split.3x1").accessibilityLabel("Board").tag(false)
                Image(systemName: "list.bullet").accessibilityLabel("List").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden().frame(width: 84)
        }
        .padding(LanditSpacing.lg)
    }

    // MARK: - Kanban

    private var kanbanLayout: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(kanbanStatuses, id: \.self) { status in
                        kanbanColumn(status: status)
                            .frame(width: max(178, (proxy.size.width - 68) / 4))
                    }
                }
                .padding(16)
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
        }
    }

    private func countLabel(_ apps: [Application]) -> String {
        let examples = apps.filter { $0.platform == "sample" }.count
        return examples == 0 ? String(apps.count) : "\(apps.count - examples) + \(examples) ex."
    }

    private func kanbanColumn(status: ApplicationStatus) -> some View {
        let apps = viewModel.columns[status] ?? []
        return VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack {
                Circle()
                    .fill(status.color)
                    .frame(width: 8, height: 8)
                Text(status.trackerLabel)
                    .lineLimit(1).minimumScaleFactor(0.85).layoutPriority(1)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer(minLength: 1)
                Text(countLabel(apps)).help("Jobs and examples").lineLimit(1).minimumScaleFactor(0.7)
                    .font(.landitMono)
                    .foregroundStyle(Color.landitTextSecondary)
            }
            .padding(.horizontal, LanditSpacing.sm)

            ScrollView(.vertical) {
                LazyVStack(spacing: LanditSpacing.sm) {
                    ForEach(apps) { app in
                        kanbanCard(app: app)
                    }
                    if apps.isEmpty {
                        Text("No applications")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, LanditSpacing.xl)
                    }
                }
            }
        }
        .padding(LanditSpacing.sm)
        .background(Color.landitTextPrimary.opacity(0.035))
        .cornerRadius(LanditRadius.md)
    }

    private func kanbanCard(app: Application) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                EmployerMark(name: app.cleanCompany)
                Spacer()
                if let score = app.matchScore { ScoreBadge(score: score) }
                stageMenu(app)
            }
            Button { AppState.shared.showJobs(id: app.id) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(app.cleanTitle).font(.headline).lineLimit(2)
                    Text(app.cleanCompany).font(.callout).foregroundStyle(Color.landitTextSecondary).lineLimit(2)
                    if app.platform == "sample" { Text("Example").font(.caption).foregroundStyle(Color.landitPurple) }
                    if let value = app.followUpDate, let date = CachedFormatters.iso8601.date(from: value),
                       app.status == "applied" || app.status == "interviewing" {
                        Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "bell")
                            .font(.callout).foregroundStyle(date < .now ? Color.landitOrange : .landitTextSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("View job and notes")
            if app.isHimalayas { Link("Himalayas", destination: URL(string: "https://himalayas.app/")!) }
        }
        .landitCard(padding: 12)
    }

    private func stageMenu(_ app: Application) -> some View {
        Menu {
            let current = ApplicationStatus(rawValue: app.status) ?? .discovered
            ForEach(current.allowedTransitions, id: \.self) { next in
                Button(next.actionTitle) { Task { await viewModel.move(app, to: next) } }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Change stage")
        .accessibilityLabel("Change stage for \(app.cleanCompany)")
    }

    // MARK: - List Layout

    private var listLayout: some View {
        List {
            ForEach(kanbanStatuses, id: \.self) { status in
                let apps = viewModel.columns[status] ?? []
                if !apps.isEmpty {
                    Section {
                        ForEach(apps) { app in
                            HStack {
                                JobRowView(application: app)
                                    .onTapGesture { AppState.shared.showJobs(id: app.id) }
                                Button("Open") { AppState.shared.showJobs(id: app.id) }
                                stageMenu(app)
                            }
                        }
                    } header: {
                        HStack {
                            Circle().fill(status.color).frame(width: 8, height: 8)
                            Text(status.trackerLabel)
                                .font(.system(size: 12, weight: .semibold))
                            Text("(\(countLabel(apps)))")
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}
