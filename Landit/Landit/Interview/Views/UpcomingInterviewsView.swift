import SwiftUI

@MainActor @Observable
final class UpcomingInterviewsViewModel {
    var focusedID: String?
    var loadError: String?
    var manualCountdowns: [InterviewCountdownItem] = []
    var showAddSheet = false
    var newCompany = ""
    var newRole = ""
    var newDate = Date()

    let calendarScanner = CalendarScanner()

    func load() async {
        let store = CountdownStore(database: AppDatabase.shared)
        do {
            manualCountdowns = try await store.fetchUpcoming()
            loadError = nil
            if let focusedID, let index = manualCountdowns.firstIndex(where: { $0.id == focusedID }) {
                let target = manualCountdowns.remove(at: index)
                manualCountdowns.insert(target, at: 0)
            }
        } catch {
            loadError = "Couldn’t load your interviews."
        }

        calendarScanner.checkStatus()
        if calendarScanner.isAuthorized {
            await calendarScanner.scanCalendar()
        }
    }

    func addManualCountdown() async {
        guard !newCompany.isEmpty else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"

        let item = InterviewCountdownItem(
            id: UUID().uuidString,
            company: newCompany,
            role: newRole,
            interviewDate: formatter.string(from: newDate),
            notificationsEnabled: true,
            createdAt: CachedFormatters.iso8601.string(from: Date())
        )

        let store = CountdownStore(database: AppDatabase.shared)
        try? await store.save(item)
        newCompany = ""
        newRole = ""
        newDate = Date()
        showAddSheet = false
        await load()
    }

    func deleteCountdown(_ item: InterviewCountdownItem) async {
        let store = CountdownStore(database: AppDatabase.shared)
        try? await store.delete(id: item.id)
        await load()
    }

    func importCalendarEvent(_ event: CalendarEvent) async {
        await calendarScanner.addToCountdowns(event)
        await load()
    }
}

struct UpcomingInterviewsView: View {
    @State private var viewModel = UpcomingInterviewsViewModel()

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Upcoming Interviews")
                        .font(.landitPageTitle)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Calendar sync and interview countdown tracker")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                Spacer()
                Button {
                    viewModel.showAddSheet = true
                } label: {
                    Label("Add Interview", systemImage: "plus")
                }
                .buttonStyle(LanditPrimaryButtonStyle())
            }
            .padding(LanditSpacing.lg)

            Divider().background(Color.landitBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                    if let error = viewModel.loadError {
                        InlineErrorBanner(message: error, retryAction: { await viewModel.load() })
                    } else {
                        manualCountdownsSection
                    }
                    calendarSyncSection

                    // Calendar events
                    if !viewModel.calendarScanner.events.isEmpty {
                        calendarEventsSection
                    }
                }
                .padding(LanditSpacing.xl)
            }
        }
        .background(Color.landitBg)
        .task {
            viewModel.focusedID = AppState.shared.requestedCountdownID
            AppState.shared.requestedCountdownID = nil
            await viewModel.load()
        }
        .sheet(isPresented: $viewModel.showAddSheet) {
            addInterviewSheet
        }
    }

    // MARK: - Calendar Sync

    @ViewBuilder
    private var calendarSyncSection: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.landitBlue)
                Text("Calendar Sync")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()

                if viewModel.calendarScanner.isAuthorized {
                    HStack(spacing: LanditSpacing.xs) {
                        Circle()
                            .fill(Color.landitGreen)
                            .frame(width: 6, height: 6)
                        Text("Connected")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitGreen)
                    }

                    Button {
                        Task { await viewModel.calendarScanner.scanCalendar() }
                    } label: {
                        HStack(spacing: LanditSpacing.xs) {
                            if viewModel.calendarScanner.isScanning {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text("Rescan")
                        }
                    }
                    .buttonStyle(LanditSecondaryButtonStyle())
                    .disabled(viewModel.calendarScanner.isScanning)
                } else {
                    Button {
                        Task { await viewModel.calendarScanner.requestAccess() }
                    } label: {
                        HStack(spacing: LanditSpacing.xs) {
                            Image(systemName: "calendar")
                            Text("Connect Calendar")
                        }
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                }
            }

            if !viewModel.calendarScanner.isAuthorized {
                HStack(spacing: LanditSpacing.md) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.landitBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scan your Mac's Calendar app for upcoming interviews")
                            .font(.landitBody)
                            .foregroundStyle(Color.landitTextSecondary)
                        Text("Works with Google Calendar, Outlook, iCloud — any calendar synced to your Mac. Landit looks for events with keywords like \"interview\", \"phone screen\", or companies from your pipeline.")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                }
                .padding(LanditSpacing.md)
                .background(Color.landitBlue.opacity(0.05))
                .cornerRadius(LanditRadius.md)
            }
        }
        .padding(LanditSpacing.lg)
        .landitCard()
    }

    // MARK: - Calendar Events

    @ViewBuilder
    private var calendarEventsSection: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Text("From Your Calendar")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                Text("\(viewModel.calendarScanner.events.count) found")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
            }

            ForEach(viewModel.calendarScanner.events) { event in
                calendarEventCard(event)
            }
        }
        .padding(LanditSpacing.lg)
        .landitCard()
    }

    private func calendarEventCard(_ event: CalendarEvent) -> some View {
        HStack(spacing: LanditSpacing.md) {
            // Date badge
            VStack(spacing: 0) {
                Text(dayAbbrev(event.startDate))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.landitTextSecondary)
                Text(dayNumber(event.startDate))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(event.daysUntil <= 3 ? Color.landitRed : Color.landitBlue)
            }
            .frame(width: 44, height: 44)
            .background(Color.landitBg)
            .cornerRadius(LanditRadius.sm)

            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                    .lineLimit(1)
                HStack(spacing: LanditSpacing.sm) {
                    Text(event.dateString)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                    Text(event.timeString)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                    if event.durationMinutes > 0 && !event.isAllDay {
                        Text("(\(event.durationMinutes) min)")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                }
                if let location = event.location, !location.isEmpty {
                    HStack(spacing: 2) {
                        Image(systemName: "mappin")
                            .font(.system(size: 9))
                        Text(location)
                            .lineLimit(1)
                    }
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
                }
            }

            Spacer()

            // Days until badge
            VStack(spacing: 0) {
                Text("\(event.daysUntil)")
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .foregroundStyle(event.daysUntil <= 3 ? Color.landitRed : Color.landitBlue)
                Text(event.daysUntil == 1 ? "day" : "days")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitTextSecondary)
            }

            // Import button
            Button {
                Task { await viewModel.importCalendarEvent(event) }
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12))
            }
            .buttonStyle(LanditGhostButtonStyle())
            .help("Add to countdown tracker")

            Text(event.calendarName)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.landitTextSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.landitBg)
                .cornerRadius(4)
        }
        .padding(LanditSpacing.md)
        .background(Color.landitBg.opacity(0.5))
        .cornerRadius(LanditRadius.md)
    }

    // MARK: - Manual Countdowns

    @ViewBuilder
    private var manualCountdownsSection: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Text("Interview Countdowns")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                Button {
                    viewModel.showAddSheet = true
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.landitBlue)
            }

            if viewModel.manualCountdowns.isEmpty && viewModel.calendarScanner.events.isEmpty {
                EmptyState(
                    icon: "calendar.badge.plus",
                    title: "No Upcoming Interviews",
                    message: "Add an interview date to start a countdown and get prep reminders.",
                    action: { viewModel.showAddSheet = true },
                    actionLabel: "Add Interview"
                )
                .frame(maxWidth: .infinity)
            } else {
                ForEach(viewModel.manualCountdowns) { item in
                    HStack(spacing: LanditSpacing.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.company)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.landitTextPrimary)
                            if !item.role.isEmpty {
                                Text(item.role)
                                    .font(.landitCaption)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            Text(item.interviewDate)
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextSecondary)
                        }

                        Spacer()

                        VStack(spacing: 0) {
                            Text("\(item.daysUntil)")
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .foregroundStyle(item.daysUntil <= 3 ? Color.landitRed : Color.landitBlue)
                            Text(item.daysUntil == 1 ? "day" : "days")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.landitTextSecondary)
                        }

                        Button {
                            Task { await viewModel.deleteCountdown(item) }
                        } label: {
                            Image(systemName: "xmark.circle").frame(width: 24, height: 24).contentShape(Rectangle())
                                .font(.system(size: 12))
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove")
                    }
                    .padding(LanditSpacing.md)
                    .background(item.id == viewModel.focusedID ? Color.routeAccent.opacity(0.12) : Color.landitBg.opacity(0.5))
                    .cornerRadius(LanditRadius.md)
                }
            }
        }
        .padding(LanditSpacing.lg)
        .landitCard()
    }

    // MARK: - Add Sheet

    private var addInterviewSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Add Interview")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                Button("Cancel") { viewModel.showAddSheet = false }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.landitTextSecondary)
            }
            .padding(LanditSpacing.lg)

            Divider().background(Color.landitBorder)

            VStack(alignment: .leading, spacing: LanditSpacing.md) {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Company")
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitTextSecondary)
                    TextField("e.g. Google", text: $viewModel.newCompany)
                        .textFieldStyle(.plain)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                        .padding(LanditSpacing.sm)
                        .background(Color.landitInput)
                        .cornerRadius(LanditRadius.md)
                }

                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Role")
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitTextSecondary)
                    TextField("e.g. Senior Software Engineer", text: $viewModel.newRole)
                        .textFieldStyle(.plain)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                        .padding(LanditSpacing.sm)
                        .background(Color.landitInput)
                        .cornerRadius(LanditRadius.md)
                }

                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Interview Date")
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitTextSecondary)
                    DatePicker("", selection: $viewModel.newDate, displayedComponents: [.date])
                        .datePickerStyle(.graphical)
                        .frame(height: 260)
                }

                Button {
                    Task { await viewModel.addManualCountdown() }
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "plus.circle.fill")
                        Text("Add Interview")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(LanditPrimaryButtonStyle())
                .disabled(viewModel.newCompany.isEmpty)
            }
            .padding(LanditSpacing.xl)
        }
        .frame(width: 400, height: 520)
        .background(Color.landitBg)
    }

    // MARK: - Helpers

    private func dayAbbrev(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f.string(from: date).uppercased()
    }

    private func dayNumber(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "d"
        return f.string(from: date)
    }
}
