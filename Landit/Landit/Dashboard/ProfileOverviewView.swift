import SwiftUI
import GRDB

/// All headline counts and suggested actions exclude the practice dataset.
struct TodaySnapshot: Sendable {
    var counts: [String: Int] = [:]
    var recent: [ApplicationStatus: [Application]] = [:]
    var due = 0
    var upcoming: InterviewCountdownItem?
    var sampleJobs = 0
    var hasSamples = false
    var averageMatch: Int?
    var practiceCount = 0

    static let stages: [ApplicationStatus] = [.discovered, .matched, .applied, .interviewing, .offer]

    static func read(_ db: Database, now: Date) throws -> Self {
        var result = Self()
        let grouped = try Row.fetchAll(db, sql: """
            SELECT status, COUNT(*) AS n FROM applications WHERE isSample = 0 GROUP BY status
            """)
        for row in grouped { result.counts[row["status"]] = row["n"] }
        for status in stages where result.counts[status.rawValue] != nil {
            result.recent[status] = try Application
                .filter(SampleData.realOnly)
                .filter(Column("status") == status.rawValue)
                .order(sql: "COALESCE(lastActivity, discoveredAt) DESC, rowid DESC")
                .limit(4).fetchAll(db)
        }
        result.sampleJobs = try Application.filter(Column("isSample") == true).fetchCount(db)
        result.hasSamples = try SampleDataSeeder.sampleRowCount(db) > 0
        result.due = try Application.filter(SampleData.realOnly)
            .filter(["applied", "interviewing"].contains(Column("status")))
            .filter(Column("followUpDate") <= CachedFormatters.iso8601.string(from: now))
            .fetchCount(db)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        result.upcoming = try InterviewCountdownItem.filter(Column("interviewDate") >= formatter.string(from: now))
            .order(Column("interviewDate").asc).fetchOne(db)
        result.averageMatch = try Int.fetchOne(db, sql: "SELECT CAST(ROUND(AVG(matchScore)) AS INTEGER) FROM applications WHERE isSample = 0")
        result.practiceCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM interviewSessions WHERE isSample = 0") ?? 0
        return result
    }

    func count(_ stage: ApplicationStatus) -> Int { counts[stage.rawValue, default: 0] }

    struct Action {
        let label: String
        let title: String
        let detail: String
        let button: String
        let section: SidebarSection
        var status: ApplicationStatus?
        var countdownID: String?
    }

    var next: Action {
        if let meeting = upcoming, meeting.daysUntil <= 1 {
            return Action(label: meeting.daysUntil == 0 ? "Interview today" : "Interview tomorrow",
                          title: meeting.company, detail: meeting.role, button: "Review interview", section: .upcoming, countdownID: meeting.id)
        }
        if due > 0 {
            return Action(label: "Follow-up time", title: due == 1 ? "One reply to check" : "\(due) replies to check",
                          detail: "Review your last contact and decide who to follow up with.",
                          button: "Review follow-ups", section: .followUps)
        }
        if let meeting = upcoming, meeting.daysUntil <= 7 {
            return Action(label: "In \(meeting.daysUntil) days", title: meeting.company,
                          detail: meeting.role, button: "Review interview", section: .upcoming, countdownID: meeting.id)
        }
        if count(.offer) > 0 {
            return Action(label: "Offers", title: "Review your offers", detail: "Check the roles that reached the offer stage.",
                          button: "Open offers", section: .jobs, status: .offer)
        }
        if count(.matched) > 0 {
            return Action(label: "Your shortlist", title: "Choose a role to pursue",
                          detail: "Review your saved roles and matches before applying.", button: "Open shortlist", section: .jobs, status: .matched)
        }
        if count(.discovered) > 0 {
            return Action(label: "Your inbox", title: "Review new opportunities",
                          detail: "Shortlist the roles you want to come back to.", button: "Review jobs", section: .jobs, status: .discovered)
        }
        if count(.interviewing) > 0 || count(.applied) > 0 {
            return Action(label: "Prepare", title: "Practice your answers", detail: "Try a mock interview while you wait for a reply.",
                          button: "Start practice", section: .practice)
        }
        return Action(label: "Get started", title: "Find your next role",
                      detail: "Choose a role and where you’d like to work. No API key needed.",
                      button: "Find jobs", section: .discovery)
    }
}

@MainActor @Observable
final class ProfileOverviewViewModel {
    var snapshot = TodaySnapshot()
    var profile: UserProfile?
    var currentStreak = 0
    var isLoading = true
    var loadError: String?
    var pipelineLoadFailed = false
    var jobsByStatus: [String: Int] { snapshot.counts }
    var jobsCount: Int { jobsByStatus.values.reduce(0, +) + snapshot.sampleJobs }
    var hasSampleData: Bool { snapshot.hasSamples }
    var isPipelineEmpty: Bool { !isLoading && !pipelineLoadFailed && jobsByStatus.isEmpty }

    func load(db: AppDatabase = .shared) async {
        defer { isLoading = false }
        do {
            snapshot = try await db.dbWriter.read { try TodaySnapshot.read($0, now: Date()) }
            pipelineLoadFailed = false
            loadError = nil
        } catch {
            pipelineLoadFailed = true
            loadError = "Couldn’t load your latest activity."
            return
        }
        do {
            profile = try await ProfileStore(database: db).fetch()
            currentStreak = try await PracticeStreak.fetch(database: db).current
        } catch { loadError = "Couldn’t refresh your profile or practice streak." }
    }
}

struct ProfileOverviewView: View {
    @State private var vm = ProfileOverviewViewModel()
    @State private var selected: ApplicationStatus?
    @State private var adding = false
    @AppStorage(SampleData.bannerDismissedKey) private var hideSamples = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var appState: AppState { .shared }
    private var stage: ApplicationStatus {
        selected ?? TodaySnapshot.stages.first { vm.snapshot.count($0) > 0 } ?? .discovered
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Today").font(.largeTitle.bold())
                    Text(Date.now, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .foregroundStyle(Color.landitTextSecondary)
                    Spacer()
                    Button { WeeklyReviewPresenter.shared.open() } label: {
                        Label("Week in review", systemImage: "calendar")
                    }
                    .buttonStyle(LanditGhostButtonStyle())
                    Button { adding = true } label: { Label("Add job", systemImage: "plus") }
                        .buttonStyle(LanditSecondaryButtonStyle(color: .routeAccent))
                }
                if let error = vm.loadError { InlineErrorBanner(message: error, retryAction: { await vm.load() }) }
                if vm.isLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                } else if !vm.pipelineLoadFailed {
                    itinerary(vm.snapshot.next)
                    if vm.hasSampleData && !hideSamples {
                        HStack {
                            Image(systemName: "info.circle")
                            Text("Example records are visible in the app. Today shows only your activity.")
                            Spacer()
                            Button("Manage examples") { appState.selectedSection = .housekeeping }
                            Button { hideSamples = true } label: { Image(systemName: "xmark") }
                                .accessibilityLabel("Dismiss example notice")
                        }
                        .font(.callout)
                        .foregroundStyle(Color.landitTextSecondary)
                    }
                    if vm.isPipelineEmpty {
                        starters
                    } else {
                        opportunityList
                    }
                    profile
                }
            }
            .padding(26)
            .frame(maxWidth: 1180)
            .frame(maxWidth: .infinity)
        }
        .background(Color.landitBg)
        .task {
            while !Task.isCancelled {
                if !RestoreCoordinator.shared.isRestoring { await vm.load() }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .sheet(isPresented: $adding) {
            AddJobSheet(store: .shared) { appState.showJobs(id: $0) }
        }
    }

    private func itinerary(_ action: TodaySnapshot.Action) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 9) {
                Text(action.label.uppercased()).tracking(1.7).font(.caption.bold()).foregroundStyle(Color.routeGold)
                Text(action.title).font(.routeTitle).foregroundStyle(Color.routeInk)
                    .lineLimit(2).truncationMode(.tail).help(action.title)
                Text(action.detail).foregroundStyle(Color.routeSky).font(.body).lineLimit(3)
                Button {
                    if action.section == .jobs { appState.showJobs(status: action.status) }
                    else {
                        appState.requestedCountdownID = action.countdownID
                        appState.selectedSection = action.section
                    }
                } label: {
                    HStack(spacing: 12) {
                        Text(action.button)
                        Image(systemName: "arrow.right")
                    }
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 15).frame(minHeight: 35)
                    .foregroundStyle(Color.routeStart).background(Color.routeInk, in: Capsule())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            FlightPath().padding(.vertical, -25).padding(.trailing, -28)
                .frame(minWidth: 138, idealWidth: 260, maxWidth: 320, minHeight: 142)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 25).padding(.horizontal, 28)
        .background(LinearGradient(colors: [.routeStart, .routeEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
    }

    private var opportunityList: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Opportunities").font(.title3.weight(.semibold))
                Spacer()
                Button("Open pipeline") { appState.selectedSection = .pipeline }.buttonStyle(.link)
            }
            HStack(spacing: 6) {
                ForEach(TodaySnapshot.stages, id: \.self) { item in
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { selected = item }
                    } label: {
                        HStack(spacing: 8) {
                            Text(item.trackerLabel).font(.callout.weight(.medium))
                            Text(vm.snapshot.count(item).formatted()).font(.body.monospacedDigit().bold())
                        }
                        .foregroundStyle(item == stage ? Color.routeAccent : Color.landitTextSecondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(item == stage ? Color.routeAccent.opacity(0.14) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == stage ? .isSelected : [])
                }
            }
            let rows = vm.snapshot.recent[stage] ?? []
            if rows.isEmpty {
                Text("No jobs in this stage yet.").foregroundStyle(Color.landitTextSecondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
            ForEach(rows) { job in
                Button { appState.showJobs(id: job.id) } label: {
                    HStack(spacing: 12) {
                        EmployerMark(name: job.cleanCompany)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(job.cleanTitle).font(.body.weight(.semibold)).lineLimit(1)
                            Text(job.cleanCompany).font(.callout).foregroundStyle(Color.landitTextSecondary).lineLimit(1)
                        }
                        Spacer()
                        if let location = job.cleanLocation {
                            Text(location).foregroundStyle(Color.landitTextSecondary).lineLimit(1).frame(maxWidth: 220, alignment: .trailing)
                        }
                        Image(systemName: "chevron.right").foregroundStyle(Color.landitTextSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if job.isHimalayas { Link("Source · Himalayas", destination: URL(string: "https://himalayas.app/")!) }
                if rows.last?.id != job.id { Divider() }
            }
            if vm.snapshot.count(stage) > rows.count {
                Button("View all \(vm.snapshot.count(stage)) jobs") { appState.showJobs(status: stage) }.buttonStyle(.link)
            }
        }
        .landitCard(padding: 18)
    }

    private var starters: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Start with what you have").font(.title3.weight(.semibold))
            Button { adding = true } label: {
                Label("Track a job you found elsewhere", systemImage: "plus.square")
            }
            Divider()
            Button { appState.selectedSection = .documents } label: {
                Label("Prepare a resume or cover letter", systemImage: "doc.text")
            }
            Divider()
            Button { appState.selectedSection = .practice } label: {
                Label("Practice for an interview", systemImage: "mic")
            }
        }
        .buttonStyle(.link)
        .landitCard()
    }

    private var profile: some View {
        DisclosureGroup("Profile and activity") {
            VStack(alignment: .leading, spacing: 10) {
                if let user = vm.profile {
                    let rows = [user.fullName, user.currentRole, user.location, user.targetRoles.value.joined(separator: ", "),
                                (user.skillsPrimary.value + user.skillsSecondary.value).joined(separator: ", ")]
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, text in
                        if !text.isEmpty { Text(text) }
                    }
                    Text("Application answers · \(ApplicationAnswers.from(commonAnswersJSON: user.commonAnswers).completenessPercent)% complete")
                    Text("Minimum match · \(user.minMatchScore)%")
                }
                Text("Practice sessions · \(vm.snapshot.practiceCount)    Streak · \(vm.currentStreak) days")
                if let average = vm.snapshot.averageMatch { Text("Average match · \(average)%") }
                Button("Edit profile") { appState.selectedSection = .settings }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }
        .font(.body).foregroundStyle(Color.landitTextSecondary)
    }
}

private struct FlightPath: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * (w - 28), y: 25 + y * (h - 50)) }
            for i in 0...5 {
                let radius = min(w * 0.66, 183) * CGFloat(i + 1) / 6
                let ring = CGRect(x: w * 0.72 - radius, y: h * 0.41 - radius, width: 2 * radius, height: 2 * radius)
                context.stroke(Path(ellipseIn: ring), with: .color(.routeSky.opacity(0.10)), lineWidth: 1)
            }
            var route = Path()
            route.move(to: p(0.03, 0.8))
            route.addCurve(to: p(0.44, 0.58), control1: p(0.34, 1.2), control2: p(0.57, 0.36))
            route.addCurve(to: p(0.64, 0.5), control1: p(0.25, 0.85), control2: p(0.58, 0.71))
            context.stroke(route, with: .color(.routeSky), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 6]))
            context.fill(Path(ellipseIn: CGRect(x: w * 0.03 - 4, y: h * 0.8 - 4, width: 8, height: 8)), with: .color(.routeGold))
            func fold(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ color: Color) {
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                path.addLine(to: c)
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
            let tip = p(0.94, 0.09)
            fold(p(0.44, 0.34), p(0.63, 0.45), tip, .routeInk)
            fold(p(0.63, 0.45), p(0.65, 0.68), tip, .routeSky)
            fold(p(0.65, 0.68), p(0.73, 0.53), tip, .routeGold)
            fold(p(0.68, 0.49), p(0.79, 0.68), tip, .routeInk)
        }
    }
}
