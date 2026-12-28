import SwiftUI
import GRDB

struct ContentView: View {
    private var appState: AppState { AppState.shared }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: 210)
            Divider()
            DetailView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Keyboard shortcuts for quick navigation
        .keyboardShortcut("1", modifiers: .command, action: { appState.selectedSection = .dashboard })
        .keyboardShortcut("2", modifiers: .command, action: { appState.selectedSection = .jobs })
        .keyboardShortcut("3", modifiers: .command, action: { appState.selectedSection = .pipeline })
        .keyboardShortcut("4", modifiers: .command, action: { appState.selectedSection = .practice })
        .keyboardShortcut("5", modifiers: .command, action: { appState.selectedSection = .coach })
        .keyboardShortcut(",", modifiers: .command, action: { appState.selectedSection = .settings })
    }
}

// MARK: - Keyboard Shortcut Helper

private extension View {
    func keyboardShortcut(_ key: Character, modifiers: EventModifiers, action: @escaping () -> Void) -> some View {
        self.background(
            Button("") { action() }
                .keyboardShortcut(KeyEquivalent(key), modifiers: modifiers)
                .opacity(0)
                .frame(width: 0, height: 0)
        )
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    private var appState: AppState { AppState.shared }
    @State private var badgeCounts: [SidebarSection: Int] = [:]
    @State private var inboxCount = 0
    @State private var overdueCount = 0
    @State private var upcomingCount = 0
    @State private var query = ""
    @FocusState private var searching: Bool

    private var matches: [SidebarSection] {
        SidebarGroup.allCases.flatMap(\.sections).filter { $0.matches(query) }
    }

    private func open(_ section: SidebarSection) {
        searching = false
        query = ""
        appState.selectedSection = section
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                LanditLogo(size: 32)
                Text("Landit").font(.title2.weight(.bold))
                Spacer()
                Button { appState.isDarkMode.toggle() } label: {
                    Image(systemName: appState.isDarkMode ? "sun.max" : "moon")
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appState.isDarkMode ? "Use light mode" : "Use dark mode")
                .help(appState.isDarkMode ? "Use light mode" : "Use dark mode")
            }
            .padding(.horizontal, 15).padding(.vertical, 12)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField("Go to…", text: $query)
                    .textFieldStyle(.plain).focused($searching)
                    .accessibilityLabel("Find a screen")
                    .onSubmit { if let first = matches.first { open(first) } }
                    .onExitCommand { query = ""; searching = false }
                if query.isEmpty {
                    Text("⌘K").font(.caption).monospaced()
                } else {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .foregroundStyle(Color.landitTextSecondary)
            .padding(.horizontal, 9).frame(height: 30)
            .background(Color.landitTextPrimary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Color.routeAccent : .clear))
            .padding(.horizontal, 12).padding(.bottom, 6)
            .keyboardShortcut("k", modifiers: .command) { searching = true }

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(SidebarGroup.allCases, id: \.self) { group in
                            let visible = group.sections.filter { $0.matches(query) }
                            if !visible.isEmpty && group != .overview {
                                Text(group.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.landitTextSecondary)
                                    .padding(.leading, 10).padding(.top, 8).padding(.bottom, 2)
                            }
                            ForEach(visible) { section in
                                SidebarButton(section: section, isSelected: appState.selectedSection == section,
                                              badgeCount: badgeCounts[section]) { open(section) }
                                    .id(section)
                            }
                        }
                        if matches.isEmpty {
                            Text("No screens found").font(.callout).padding(10)
                        }
                    }
                    .padding(.horizontal, 9).padding(.bottom, 12)
                }
                .onChange(of: appState.selectedSection) { _, new in scroll.scrollTo(new) }
            }
        }
        .background(Color.landitSidebar)
        .task {
            // Expire listings even if the user goes straight to their tracker.
            var reportedFailure = false
            while !Task.isCancelled {
                if !RestoreCoordinator.shared.isRestoring {
                    do {
                        try await ApplicationStore.shared.retireHimalayas()
                        reportedFailure = false
                    } catch {
                        if !Task.isCancelled && !reportedFailure {
                            ToastManager.shared.show("Could not refresh expired listings.", style: .error)
                            reportedFailure = true
                        }
                    }
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task {
            // Observe application badge counts (inbox + overdue follow-ups)
            let badgeObservation = ValueObservation.tracking { db -> (Int, Int) in
                let inbox = try Application
                    .filter(SampleData.realOnly)
                    .filter(Column("status") == ApplicationStatus.discovered.rawValue)
                    .fetchCount(db)
                let now = CachedFormatters.iso8601.string(from: Date())
                let overdue = try Application
                    .filter(SampleData.realOnly)
                    .filter(Column("followUpDate") != nil)
                    .filter(Column("followUpDate") <= now)
                    .filter(Column("status") == ApplicationStatus.applied.rawValue || Column("status") == ApplicationStatus.interviewing.rawValue)
                    .fetchCount(db)
                return (inbox, overdue)
            }
            do {
                for try await (inbox, overdue) in badgeObservation.values(in: AppDatabase.shared.dbWriter) {
                    inboxCount = inbox
                    overdueCount = overdue
                    rebuildBadges()
                }
            } catch { /* observation cancelled */ }
        }
        .task {
            // Observe upcoming interview count (different table)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            let countdownObservation = ValueObservation.tracking { db -> Int in
                let todayStr = formatter.string(from: Date())
                return try InterviewCountdownItem
                    .filter(Column("interviewDate") >= todayStr)
                    .fetchCount(db)
            }
            do {
                for try await count in countdownObservation.values(in: AppDatabase.shared.dbWriter) {
                    upcomingCount = count
                    rebuildBadges()
                }
            } catch { /* observation cancelled */ }
        }
    }

    private func rebuildBadges() {
        var counts: [SidebarSection: Int] = [:]
        if inboxCount > 0 { counts[.jobs] = inboxCount }
        if overdueCount > 0 { counts[.followUps] = overdueCount }
        if upcomingCount > 0 { counts[.upcoming] = upcomingCount }
        badgeCounts = counts
    }
}

private struct SidebarButton: View {
    let section: SidebarSection
    let isSelected: Bool
    let badgeCount: Int?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? Color.routeAccent : Color.landitTextSecondary)
                Text(section.title).font(.body.weight(isSelected ? .semibold : .regular))
                Spacer(minLength: 3)
                if let count = badgeCount {
                    Text(section == .jobs ? "Inbox \(count)" : count.formatted()).font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(Color.routeAccent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.routeAccent.opacity(0.11), in: Capsule())
                }
            }
            .foregroundStyle(isSelected ? Color.routeAccent : Color.landitTextPrimary)
            .padding(.horizontal, 9)
            .frame(minHeight: 29)
            .background(isSelected ? Color.routeAccent.opacity(0.14) : Color.landitTextPrimary.opacity(hovered ? 0.06 : 0),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Detail Router

struct DetailView: View {
    private var appState: AppState { AppState.shared }

    var body: some View {
        let db = AppDatabase.shared
        VStack(spacing: 0) {
            Group {
                switch appState.selectedSection {
                case .dashboard:
                    ProfileOverviewView()
                case .contextGraph:
                    ContextGraphView()
                case .jobs:
                    JobsListView(store: ApplicationStore(database: db))
                case .discovery:
                    DiscoveryConfigView()
                case .upcoming:
                    UpcomingInterviewsView()
                case .practice:
                    InterviewSetupView()
                case .record:
                    RecordingStudioView()
                case .studio:
                    InterviewStudioView()
                case .coach:
                    CareerCoachView()
                case .pipeline:
                    PipelineView(store: ApplicationStore(database: db))
                case .contacts:
                    ContactsListView(store: ContactStore(database: db))
                case .followUps:
                    FollowUpsView(store: ApplicationStore(database: db))
                case .offers:
                    OffersView(store: OfferStore(database: db))
                case .housekeeping:
                    HousekeepingView()
                case .documents:
                    PrepareHubView()
                case .insights:
                    MarketDataView()
                case .settings:
                    SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        }
    }
}
