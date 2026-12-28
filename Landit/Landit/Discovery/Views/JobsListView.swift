import SwiftUI
import GRDB

@MainActor @Observable
final class JobsListViewModel {
    var applications: [Application] = []
    var selectedApp: Application?
    var requestedID: String?
    var displayLimit = 500
    var searchText: String = ""
    var statusFilter: ApplicationStatus? = nil
    var platformFilter: String? = nil
    var minScore: Double = 0
    var sortBy: ApplicationStore.SortField = .discoveredAt
    var sortAscending: Bool = false
    var isLoading: Bool = true
    var loadError: String?
    var totalCount: Int = 0
    var exampleCount = 0
    var availablePlatforms: [String] = []

    private var store: ApplicationStore?
    private var observationTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?

    func setup(store: ApplicationStore) {
        self.store = store
    }

    /// True when any search/filter narrows the list, so an empty list means
    /// "no matches" rather than "no jobs yet".
    var hasActiveFilters: Bool {
        !searchText.isEmpty || statusFilter != nil || platformFilter != nil || minScore > 0
    }

    /// Resets every filter to its default. Callers restart observation.
    func clearFilters() {
        searchText = ""
        statusFilter = nil
        platformFilter = nil
        minScore = 0
    }

    func debouncedSearch() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            restartObservation()
        }
    }

    func startObserving() {
        restartObservation()
    }

    func stopObserving() {
        observationTask?.cancel()
        observationTask = nil
        searchDebounceTask?.cancel()
    }

    func restartObservation() {
        observationTask?.cancel()
        let currentStatus = statusFilter
        let currentMinScore = minScore > 0 ? Int(minScore) : nil
        let currentSearch = searchText.isEmpty ? nil : searchText
        let currentSortBy = sortBy
        let currentAscending = sortAscending
        let currentPlatform = platformFilter
        let limit = displayLimit
        let preferred = hasActiveFilters ? nil : requestedID
        let hideExamples = currentStatus != nil && currentPlatform != "sample"

        guard let store else { return }
        let observation = ValueObservation.tracking { db -> (rows: [Application], platforms: [String], count: Int, examples: Int) in
            var query = Application.all()

            if hideExamples { query = query.filter(SampleData.realOnly) }
            if let status = currentStatus {
                query = query.filter(Column("status") == status.rawValue)
            }
            if let minScore = currentMinScore {
                query = query.filter(Column("matchScore") >= minScore)
            }
            if let search = currentSearch, !search.isEmpty {
                query = query.filter(
                    Column("title").like("%\(search)%") ||
                    Column("company").like("%\(search)%") ||
                    Column("location").like("%\(search)%") ||
                    Column("notes").like("%\(search)%")
                )
            }

            let ordering: SQLOrderingTerm
            switch currentSortBy {
            case .discoveredAt: ordering = currentAscending ? Column("discoveredAt").asc : Column("discoveredAt").desc
            case .score: ordering = currentAscending ? Column("matchScore").asc : Column("matchScore").desc
            case .company: ordering = currentAscending ? Column("company").asc : Column("company").desc
            case .status: ordering = currentAscending ? Column("status").asc : Column("status").desc
            case .datePosted: ordering = currentAscending ? Column("datePosted").asc : Column("datePosted").desc
            case .salary: ordering = currentAscending ? Column("salaryMax").asc : Column("salaryMax").desc
            }

            // Filter the whole collection before limiting the display. A
            // smaller source can otherwise disappear behind 500 newer jobs.
            var platforms = try String.fetchAll(db, sql: "SELECT DISTINCT platform FROM applications ORDER BY platform")
            if let platform = currentPlatform, !platform.isEmpty {
                if !platforms.contains(platform) { platforms.append(platform) }
                query = query.filter(Column("platform") == platform)
            }
            var rows = try query.order(ordering, Column("rowid").desc).limit(limit).fetchAll(db)
            if let preferred, let target = try Application.fetchOne(db, key: preferred) {
                rows.removeAll { $0.id == preferred }
                rows.insert(target, at: 0)
            }
            return try (rows, platforms, query.fetchCount(db), query.filter(Column("isSample") == true).fetchCount(db))
        }

        observationTask = Task {
            do {
                for try await result in observation.values(in: store.database.dbWriter) {
                    guard !Task.isCancelled else { return }
                    self.applications = result.rows
                    self.totalCount = result.count
                    self.exampleCount = result.examples
                    self.availablePlatforms = result.platforms
                    self.isLoading = false
                    self.loadError = nil

                    let wanted = self.requestedID ?? self.selectedApp?.id
                    self.selectedApp = result.rows.first { $0.id == wanted } ?? result.rows.first
                    if self.hasActiveFilters { self.requestedID = nil }
                }
            } catch {
                if !(error is CancellationError) {
                    self.applications = []
                    self.loadError = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    func updateStatus(id: String, status: ApplicationStatus) async {
        guard let store else { return }
        do {
            try await store.updateStatus(id: id, status: status)
        } catch {
            ToastManager.shared.show("Failed to update job status", style: .error)
        }
        // No need to manually reload — observation will push updated data
    }
}

struct JobsListView: View {
    @State private var viewModel = JobsListViewModel()
    let store: ApplicationStore
    @State private var adding = false

    var body: some View {
        HSplitView {
            // Left: list
            VStack(spacing: 0) {
                filterBar
                Divider().background(Color.landitBorder)
                jobList
            }
            .frame(minWidth: 365, idealWidth: 420)

            // Right: detail
            if let app = viewModel.selectedApp {
                JobDetailView(application: app, store: store) { newStatus in
                    Task { await viewModel.updateStatus(id: app.id, status: newStatus) }
                }
                .id(app.id)
                .frame(minWidth: 360)
            } else {
                EmptyState(
                    icon: "briefcase",
                    title: "Select a Job",
                    message: "Choose a job from the list to view details"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.landitBg)
        .task {
            let state = AppState.shared
            if state.requestedJobsPlatform != nil || state.requestedJobID != nil || state.requestedJobStatus != nil {
                viewModel.clearFilters()
                viewModel.platformFilter = state.requestedJobsPlatform
                viewModel.statusFilter = state.requestedJobStatus
                viewModel.requestedID = state.requestedJobID
                state.requestedJobsPlatform = nil
                state.requestedJobID = nil
                state.requestedJobStatus = nil
            }
            viewModel.setup(store: store)
            viewModel.startObserving()
        }
        .sheet(isPresented: $adding) {
            AddJobSheet(store: store) { id in
                viewModel.clearFilters()
                viewModel.requestedID = id
                viewModel.restartObservation()
            }
        }
        .onDisappear {
            viewModel.stopObserving()
        }
        .onChange(of: viewModel.searchText) { _, _ in
            viewModel.debouncedSearch()
        }
        .onChange(of: viewModel.statusFilter) { _, _ in
            viewModel.restartObservation()
        }
        .onChange(of: viewModel.sortBy) { _, _ in
            viewModel.restartObservation()
        }
        .onChange(of: viewModel.platformFilter) { _, _ in
            viewModel.restartObservation()
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("My jobs").font(.title2.bold())
                Text(viewModel.exampleCount > 0
                     ? "\(viewModel.totalCount - viewModel.exampleCount) + \(viewModel.exampleCount) examples"
                     : viewModel.totalCount.formatted())
                    .font(.callout).monospacedDigit()
                    .foregroundStyle(Color.landitTextSecondary)
                Spacer()
                Button { adding = true } label: { Label("Add job", systemImage: "plus") }
                    .buttonStyle(LanditSecondaryButtonStyle(color: .routeAccent))
            }
            HStack(spacing: 8) {
                SearchBar(text: $viewModel.searchText, placeholder: "Role, company or notes")
                Menu {
                    Picker("Stage", selection: $viewModel.statusFilter) {
                        Text("All stages").tag(ApplicationStatus?.none)
                        ForEach(ApplicationStatus.allCases, id: \.self) { status in
                            Text(status.trackerLabel).tag(Optional(status))
                        }
                    }
                    Picker("Source", selection: $viewModel.platformFilter) {
                        Text("All sources").tag(String?.none)
                        ForEach(viewModel.availablePlatforms, id: \.self) { platform in
                            let label = JobRowView.platformLabel(platform)
                            Text(platform.hasPrefix("jobspy_") ? "\(label) via JobSpy" : label).tag(Optional(platform))
                        }
                    }
                    Divider()
                    Picker("Sort by", selection: $viewModel.sortBy) {
                        Text("Discovered").tag(ApplicationStore.SortField.discoveredAt)
                        Text("Posted").tag(ApplicationStore.SortField.datePosted)
                        Text("Score").tag(ApplicationStore.SortField.score)
                        Text("Salary").tag(ApplicationStore.SortField.salary)
                        Text("Company").tag(ApplicationStore.SortField.company)
                    }
                    Toggle("Ascending", isOn: $viewModel.sortAscending)
                } label: { Label("Filter", systemImage: "line.3.horizontal.decrease.circle") }
                .fixedSize()
            }
            if viewModel.statusFilter != nil || viewModel.platformFilter != nil {
                HStack {
                    Text([viewModel.statusFilter?.trackerLabel, viewModel.platformFilter.map(JobRowView.platformLabel)]
                        .compactMap { $0 }.joined(separator: " · ")).font(.callout.weight(.semibold))
                    Spacer()
                    Button("Clear filters") { viewModel.clearFilters() }.buttonStyle(.link)
                }
            }
        }
        .padding(16)
        .onChange(of: viewModel.sortAscending) { _, _ in viewModel.restartObservation() }
    }

    private var jobList: some View {
        Group {
            if viewModel.isLoading {
                VStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { _ in SkeletonRowView() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let loadError = viewModel.loadError {
                GracefulErrorView(
                    message: "We couldn't load your jobs right now",
                    details: loadError,
                    retryAction: { viewModel.startObserving() }
                )
            } else if viewModel.applications.isEmpty {
                if viewModel.hasActiveFilters {
                    EmptyState(
                        icon: "line.3.horizontal.decrease.circle",
                        title: "No Matches",
                        message: "No jobs match your current search and filters.",
                        action: {
                            viewModel.clearFilters()
                            viewModel.restartObservation()
                        },
                        actionLabel: "Clear Filters"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    IllustratedEmptyState(
                        mascot: DogMascot(size: 120),
                        title: "No Jobs Yet",
                        message: "Add a job you found or search for roles in Find jobs.",
                        action: { AppState.shared.selectedSection = .discovery },
                        actionLabel: "Find jobs"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                List(selection: Binding(
                    get: { viewModel.selectedApp?.id },
                    set: { id in
                        guard let id, let value = viewModel.applications.first(where: { $0.id == id }) else { return }
                        if id != viewModel.requestedID { viewModel.requestedID = nil }
                        viewModel.selectedApp = value
                    }
                )) {
                    ForEach(viewModel.applications) { app in
                        JobRowView(application: app, selected: viewModel.selectedApp?.id == app.id)
                        .tag(app.id)
                        .listRowBackground(
                            viewModel.selectedApp?.id == app.id
                                ? Color.routeAccent.opacity(0.12)
                                : Color.clear
                        )
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                    }
                    if viewModel.applications.count < viewModel.totalCount {
                        Button("Load more jobs") {
                            viewModel.displayLimit += 500
                            viewModel.restartObservation()
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
