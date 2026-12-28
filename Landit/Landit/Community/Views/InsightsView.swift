import SwiftUI

@MainActor @Observable
final class InsightsViewModel {
    var insights: [SalaryInsight] = []
    var isLoading = false
    var errorMessage: String?
    var targetRoles: [String] = []
    var lastFetched: Date?
    var pipelineAvgSalary: Int?
    var pipelineJobCount: Int = 0

    // Ad-hoc role lookup (separate from target-role cached results)
    var lookupQuery: String = ""
    var lookupLocation: String = ""  // empty = National
    var lookupResults: [SalaryInsight] = []
    var lookupInFlight: Bool = false
    var lookupError: String?

    /// Live typeahead suggestions for the lookup query — sourced from the
    /// shared 500+ JobRoles catalog so users discover what they can actually
    /// search for instead of guessing.
    var lookupSuggestions: [JobRoles.Role] = []
    var showLookupSuggestions: Bool = false

    func updateLookupSuggestions() {
        let q = lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            lookupSuggestions = []
            showLookupSuggestions = false
            return
        }
        lookupSuggestions = JobRoles.search(q, limit: 8)
        showLookupSuggestions = !lookupSuggestions.isEmpty
    }

    func selectSuggestion(_ role: JobRoles.Role) {
        lookupQuery = role.title
        lookupSuggestions = []
        showLookupSuggestions = false
    }

    private let cacheStore = SalaryCacheStore(database: AppDatabase.shared)

    var cacheAge: String? {
        guard let date = lastFetched else { return nil }
        let interval = Date().timeIntervalSince(date)
        if interval < 3600 { return "Updated \(Int(interval / 60)) min ago" }
        if interval < 86400 { return "Updated \(Int(interval / 3600))h ago" }
        let days = Int(interval / 86400)
        return "Updated \(days)d ago"
    }

    func load() async {
        isLoading = true
        errorMessage = nil

        // Load target roles
        let profileStore = ProfileStore(database: AppDatabase.shared)
        do {
            if let profile = try await profileStore.fetch() {
                targetRoles = profile.targetRoles.value
            }
        } catch {
            ToastManager.shared.show("Couldn't load your profile", style: .error)
        }

        // Load pipeline salary stats
        await loadPipelineSalaries()

        // Opening this tab must never transmit roles, even when the cache is stale.
        do {
            insights = try await cacheStore.fetchAll().map { $0.toInsight }
            lastFetched = try await cacheStore.lastFetchDate()
        } catch {
            ToastManager.shared.show("Couldn't load cached salary data", style: .error)
        }
        isLoading = false
    }

    func refreshFromNetwork() async {
        isLoading = true
        errorMessage = nil

        let service = SalaryDataService()
        let matched = await service.matchRoles(targetRoles)

        var results: [SalaryInsight] = []
        for match in matched.prefix(5) {
            let bls = await service.fetchBLSSalary(socCode: match.socCode)
            let h1b = await service.fetchH1BSalaries(jobTitle: match.role)
            results.append(SalaryInsight(
                role: match.role,
                blsLabel: match.label,
                bls: bls,
                h1b: h1b
            ))
        }

        insights = results
        lastFetched = Date()

        if results.isEmpty || results.allSatisfy({ $0.bls == nil && $0.h1b == nil }) {
            errorMessage = "Could not fetch salary data. BLS API may be rate-limited — try again later."
        } else {
            // Cache results
            let entries = results.map { SalaryCacheEntry.from(insight: $0) }
            do {
                try await cacheStore.save(entries)
            } catch {
                ToastManager.shared.show("Couldn't cache salary data — results may not persist", style: .warning)
            }
        }

        isLoading = false
    }

    /// Ad-hoc lookup — user types any role and we fetch fresh BLS/H1B data
    /// without touching the cached target-role insights.
    func lookupRole() async {
        let trimmed = lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lookupInFlight = true
        lookupError = nil
        showLookupSuggestions = false

        let service = SalaryDataService()
        let matched = await service.matchRoles([trimmed])
        guard let match = matched.first else {
            lookupError = "Couldn't match \"\(trimmed)\" to a known role. Try a simpler term like \"software engineer\" or \"product manager\"."
            lookupInFlight = false
            return
        }

        let location = lookupLocation.trimmingCharacters(in: .whitespacesAndNewlines)
        let locationParam: String? = location.isEmpty ? nil : location

        let bls = await service.fetchBLSSalary(socCode: match.socCode, location: locationParam)
        let h1b = await service.fetchH1BSalaries(jobTitle: match.role, location: locationParam)

        // Dedupe by role + location combo so the same title in two cities both stick.
        let dedupeKey = "\(trimmed.lowercased())|\(location.lowercased())"
        let insight = SalaryInsight(
            role: trimmed,
            blsLabel: match.label,
            bls: bls,
            h1b: h1b,
            locationLabel: location.isEmpty ? "National" : location
        )
        lookupResults.removeAll {
            "\($0.role.lowercased())|\(($0.locationLabel ?? "").lowercased())" == dedupeKey
        }
        lookupResults.insert(insight, at: 0)
        if bls == nil && h1b == nil {
            lookupError = "No salary data available for \"\(trimmed)\"\(location.isEmpty ? "" : " in \(location)"). Try a broader title or remove the location."
        }
        lookupInFlight = false
    }

    func clearLookups() {
        lookupResults.removeAll()
        lookupError = nil
        lookupQuery = ""
    }

    private func loadPipelineSalaries() async {
        let appStore = ApplicationStore(database: AppDatabase.shared)
        let apps: [Application]
        do {
            // Market analytics: sample jobs (KIN-18) would skew the average.
            apps = try await appStore.fetchAll(limit: 500, includeSample: false)
        } catch {
            ToastManager.shared.show("Couldn't load pipeline salary data", style: .error)
            return
        }
        let withSalary = apps.filter { ($0.salaryMin ?? 0) > 0 || ($0.salaryMax ?? 0) > 0 }
        pipelineJobCount = withSalary.count
        guard !withSalary.isEmpty else { return }
        let total = withSalary.reduce(0) { sum, app in
            let mid = ((app.salaryMin ?? 0) + (app.salaryMax ?? 0)) / 2
            return sum + (mid > 0 ? mid : (app.salaryMax ?? app.salaryMin ?? 0))
        }
        pipelineAvgSalary = total / withSalary.count
    }
}

struct InsightsView: View {
    @State private var viewModel = InsightsViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                heroHeader

                // Pipeline comparison (if salary data exists)
                if let avg = viewModel.pipelineAvgSalary, avg > 0 {
                    HStack(spacing: LanditSpacing.lg) {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .font(.system(size: 24))
                            .foregroundStyle(Color.landitGreen)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your Pipeline Average")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.landitTextSecondary)
                            Text(formatSalary(avg))
                                .font(.system(size: 24, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.landitGreen)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Jobs with salary")
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextTertiary)
                            Text("\(viewModel.pipelineJobCount)")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color.landitTextPrimary)
                        }
                    }
                    .landitCard()
                }

                // Ad-hoc role lookup — lets users query any role without
                // having to add it to their profile first.
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    HStack(spacing: LanditSpacing.sm) {
                        // Gradient icon tile to match Notes/Cover Letter studios
                        ZStack {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.landitOrange, Color.landitRed],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 32, height: 32)
                                .shadow(color: Color.landitOrange.opacity(0.4), radius: 4, y: 1)
                            Image(systemName: "sparkle.magnifyingglass")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Look up any role")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.landitTextPrimary)
                            Text("Fetch live BLS and H1B data on demand")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.landitTextTertiary)
                        }
                        Spacer()
                        if !viewModel.lookupResults.isEmpty {
                            Button("Clear") { viewModel.clearLookups() }
                                .buttonStyle(.plain)
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextTertiary)
                        }
                    }

                    HStack(spacing: LanditSpacing.sm) {
                        // Role typeahead — wraps the TextField in a ZStack so the
                        // suggestions dropdown can float beneath without affecting
                        // the row layout. Reuses JobRoles.search() / .icon() / .colorRGB().
                        ZStack(alignment: .topLeading) {
                            TextField("Search 500+ roles — Software Engineer, Nurse, Lawyer, Teacher…", text: $viewModel.lookupQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(Color.landitTextPrimary)
                                .padding(.horizontal, LanditSpacing.md)
                                .padding(.vertical, 10)
                                .background(Color.landitBg)
                                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                                .overlay(
                                    RoundedRectangle(cornerRadius: LanditRadius.sm)
                                        .stroke(Color.landitBorder, lineWidth: 1)
                                )
                                .onChange(of: viewModel.lookupQuery) { _, _ in
                                    viewModel.updateLookupSuggestions()
                                }
                                .onSubmit {
                                    viewModel.showLookupSuggestions = false
                                    Task { await viewModel.lookupRole() }
                                }
                        }
                        .frame(maxWidth: .infinity)

                        // Location filter — type a state or pick from common ones.
                        // Empty = National (default).
                        HStack(spacing: 4) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.landitTextTertiary)
                            TextField("National", text: $viewModel.lookupLocation)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(Color.landitTextPrimary)
                                .frame(width: 110)
                                .onSubmit {
                                    Task { await viewModel.lookupRole() }
                                }
                            Menu {
                                Button("National (clear)") { viewModel.lookupLocation = "" }
                                Divider()
                                // All 50 states + DC, alphabetised so the menu
                                // is scannable. Picking one swaps the text field
                                // value; manual typing still works for cities.
                                ForEach(InsightsView.allUSStates, id: \.self) { state in
                                    Button(state) { viewModel.lookupLocation = state }
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Color.landitTextTertiary)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .frame(width: 14)
                        }
                        .padding(.horizontal, LanditSpacing.sm)
                        .padding(.vertical, 10)
                        .background(Color.landitBg)
                        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                        .overlay(
                            RoundedRectangle(cornerRadius: LanditRadius.sm)
                                .stroke(Color.landitBorder, lineWidth: 1)
                        )

                        Button {
                            Task { await viewModel.lookupRole() }
                        } label: {
                            HStack(spacing: LanditSpacing.xs) {
                                if viewModel.lookupInFlight {
                                    ProgressView().controlSize(.small).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "sparkle.magnifyingglass")
                                        .font(.system(size: 12, weight: .bold))
                                }
                                Text("Fetch")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, LanditSpacing.md)
                            .padding(.vertical, 10)
                            .background(
                                LinearGradient(
                                    colors: [Color.landitOrange, Color.landitRed],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                            .shadow(color: Color.landitOrange.opacity(0.35), radius: 4, y: 1)
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .disabled(viewModel.lookupInFlight || viewModel.lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    // Typeahead suggestions — show as inline list under the input.
                    // Inline (not overlay) so it never gets clipped by the parent
                    // ScrollView and the user can clearly see they're picking from
                    // a curated, queryable set.
                    if viewModel.showLookupSuggestions && !viewModel.lookupSuggestions.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(viewModel.lookupSuggestions.enumerated()), id: \.element.id) { index, role in
                                let rgb = JobRoles.colorRGB(for: role.domain)
                                let color = Color(red: rgb.0, green: rgb.1, blue: rgb.2)
                                Button {
                                    viewModel.selectSuggestion(role)
                                    Task { await viewModel.lookupRole() }
                                } label: {
                                    HStack(spacing: LanditSpacing.sm) {
                                        Image(systemName: JobRoles.icon(for: role.domain))
                                            .font(.system(size: 11))
                                            .foregroundStyle(color)
                                            .frame(width: 16)
                                        Text(role.title)
                                            .font(.system(size: 13))
                                            .foregroundStyle(Color.landitTextPrimary)
                                        Spacer()
                                        Text(role.domain.rawValue)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(color)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(color.opacity(0.12))
                                            .clipShape(Capsule())
                                    }
                                    .padding(.horizontal, LanditSpacing.md)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if index < viewModel.lookupSuggestions.count - 1 {
                                    Divider().background(Color.landitBorder.opacity(0.5))
                                }
                            }
                        }
                        .background(Color.landitBg)
                        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                        .overlay(
                            RoundedRectangle(cornerRadius: LanditRadius.sm)
                                .stroke(Color.landitBorder, lineWidth: 1)
                        )
                    }

                    if let err = viewModel.lookupError {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.landitYellow)
                            Text(err)
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                    }
                }
                .landitCard()

                // Lookup results appear right below the input, before the
                // cached target-role insights.
                if !viewModel.lookupResults.isEmpty {
                    VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                        Text("Lookup Results")
                            .font(.landitSectionHeader)
                            .foregroundStyle(Color.landitTextPrimary)
                        ForEach(viewModel.lookupResults) { insight in
                            salaryCard(insight)
                        }
                    }
                }

                if viewModel.isLoading && viewModel.insights.isEmpty {
                    MascotLoadingView(mascot: FoxMascot(size: 90), message: "Fetching salary data for your target roles...")
                    .padding(LanditSpacing.xxl)
                } else if viewModel.insights.isEmpty {
                    if viewModel.targetRoles.isEmpty {
                        EmptyState(
                            icon: "briefcase",
                            title: "Set Your Target Roles",
                            message: "Add target roles to your profile in Settings to see salary benchmarks for your field.",
                            action: { AppState.shared.selectedSection = .settings },
                            actionLabel: "Open Settings"
                        )
                        .frame(maxWidth: .infinity)
                    } else {
                        EmptyState(
                            icon: "chart.bar",
                            title: "Look up salary benchmarks",
                            message: viewModel.errorMessage ?? "Fetch salary data for up to five target roles. This sends job titles to H1B Data and occupation codes to the Bureau of Labor Statistics.",
                            action: { Task { await viewModel.refreshFromNetwork() } },
                            actionLabel: viewModel.errorMessage == nil ? "Fetch salaries" : "Try again"
                        )
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    ForEach(viewModel.insights) { insight in
                        salaryCard(insight)
                    }
                }

                // Data sources — privacy line folded in to reduce clutter
                VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(Color.landitGreen)
                            .font(.system(size: 11))
                        Text("Data Sources")
                            .font(.landitSectionHeader)
                            .foregroundStyle(Color.landitTextPrimary)
                    }
                    Text("Public BLS wage statistics and DOL H1B filings. Nothing personal is shared. Everything is cached locally.")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                        .padding(.bottom, 4)
                    sourceRow(icon: "building.columns", name: "Bureau of Labor Statistics", detail: "Occupational Employment & Wage Statistics (OES)")
                    sourceRow(icon: "doc.text", name: "H1B LCA Disclosure", detail: "Department of Labor certified salary data")
                }
                .landitCard()
            }
            .padding(LanditSpacing.xl)
        }
        .background(Color.landitBg)
        .task {
            await viewModel.load()
        }
    }

    /// Hero header with the fox mascot, title, cache age, and a ghost refresh.
    /// Replaces the old plain HStack title row — less clutter, more personality.
    private var heroHeader: some View {
        HStack(alignment: .center, spacing: LanditSpacing.lg) {
            FoxMascot(size: 110, accent: .landitOrange)
                .frame(width: 110, height: 110)

            VStack(alignment: .leading, spacing: 6) {
                Text("Salary Insights")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.landitOrange, Color.landitRed],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                Text("Refreshing shares role titles with H1B Data and occupation codes with BLS.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitTextSecondary)
                HStack(spacing: LanditSpacing.sm) {
                    if let age = viewModel.cacheAge {
                        HStack(spacing: 4) {
                            Circle().fill(Color.landitGreen).frame(width: 6, height: 6)
                            Text(age)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.landitTextTertiary)
                        }
                    }
                    Button {
                        Task { await viewModel.refreshFromNetwork() }
                    } label: {
                        HStack(spacing: 5) {
                            if viewModel.isLoading {
                                ProgressView().controlSize(.mini).scaleEffect(0.7)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            Text("Refresh")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Color.landitTextSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.landitCard.opacity(0.7))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.landitBorder, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .disabled(viewModel.isLoading)
                }
                .padding(.top, 2)
            }

            Spacer()
        }
        .padding(.vertical, LanditSpacing.md)
        .padding(.horizontal, LanditSpacing.xl)
        .background(
            RoundedRectangle(cornerRadius: LanditRadius.lg)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.landitOrange.opacity(0.08),
                            Color.landitRed.opacity(0.04),
                            Color.clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.lg)
                .stroke(Color.landitOrange.opacity(0.15), lineWidth: 1)
        )
    }

    private func salaryCard(_ insight: SalaryInsight) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.lg) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(insight.role)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.landitTextPrimary)
                        // Show the geographic scope as a chip so identical-looking
                        // numbers from different locations are clearly distinguishable.
                        if let scope = insight.bls?.areaLabel ?? insight.locationLabel {
                            HStack(spacing: 3) {
                                Image(systemName: "mappin.circle.fill")
                                    .font(.system(size: 9))
                                Text(scope)
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(Color.landitBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.landitBlue.opacity(0.1))
                            .clipShape(Capsule())
                        }
                    }
                    Text("BLS: \(insight.blsLabel)")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()
                // Show pipeline comparison if available
                if let avg = viewModel.pipelineAvgSalary, let median = insight.bls?.median ?? insight.h1b?.median {
                    let diff = avg - median
                    let pct = median > 0 ? (Double(diff) / Double(median)) * 100 : 0
                    HStack(spacing: 4) {
                        Image(systemName: diff >= 0 ? "arrow.up.right" : "arrow.down.right")
                            .font(.system(size: 10))
                        Text(String(format: "%+.0f%%", pct))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(diff >= 0 ? Color.landitGreen : Color.landitRed)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((diff >= 0 ? Color.landitGreen : Color.landitRed).opacity(0.1))
                    .cornerRadius(LanditRadius.sm)
                    .help("Your pipeline avg vs market median")
                }
            }

            if let bls = insight.bls {
                VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                    Text("National Salary (BLS \(bls.year))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitBlue)

                    HStack(spacing: LanditSpacing.lg) {
                        salaryItem(label: "25th Pct", value: bls.p25, color: .landitTextSecondary)
                        salaryItem(label: "Median", value: bls.median, color: .landitGreen)
                        salaryItem(label: "Mean", value: bls.mean, color: .landitBlue)
                        salaryItem(label: "75th Pct", value: bls.p75, color: .landitPurple)
                        salaryItem(label: "90th Pct", value: bls.p90, color: .landitOrange)
                    }

                    salaryRangeBar(low: bls.p25, mid: bls.median, high: bls.p90)
                }
            }

            if let h1b = insight.h1b {
                VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                    HStack {
                        Text("H1B Salary Data (\(h1b.year))")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.landitPurple)
                        Spacer()
                        Text("\(h1b.count) filings")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextTertiary)
                    }

                    HStack(spacing: LanditSpacing.lg) {
                        salaryItem(label: "25th Pct", value: h1b.p25, color: .landitTextSecondary)
                        salaryItem(label: "Median", value: h1b.median, color: .landitGreen)
                        salaryItem(label: "Average", value: h1b.average, color: .landitBlue)
                        salaryItem(label: "75th Pct", value: h1b.p75, color: .landitPurple)
                    }
                }
            }

            if insight.bls == nil && insight.h1b == nil {
                Text("No salary data available for this role.")
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
        .landitCard()
    }

    private func salaryItem(label: String, value: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(formatSalary(value))
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Color.landitTextTertiary)
        }
    }

    private func salaryRangeBar(low: Int, mid: Int, high: Int) -> some View {
        GeometryReader { geo in
            let range = Double(high - low)
            let midPos = range > 0 ? (Double(mid - low) / range) * geo.size.width : geo.size.width / 2

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.landitGreen.opacity(0.15))
                    .frame(height: 6)

                RoundedRectangle(cornerRadius: 3)
                    .fill(
                        LinearGradient(
                            colors: [Color.landitBlue, Color.landitGreen, Color.landitPurple],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 6)

                Circle()
                    .fill(Color.landitGreen)
                    .frame(width: 10, height: 10)
                    .offset(x: midPos - 5)
            }
        }
        .frame(height: 10)
    }

    private func sourceRow(icon: String, name: String, detail: String) -> some View {
        HStack(spacing: LanditSpacing.md) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Color.landitBlue)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.landitTextPrimary)
                Text(detail)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
            }
        }
    }

    /// All 50 US states + DC, alphabetised. Used by the location picker menu.
    /// SalaryDataService.stateFIPS(for:) recognises every entry here.
    static let allUSStates: [String] = [
        "Alabama", "Alaska", "Arizona", "Arkansas", "California", "Colorado",
        "Connecticut", "Delaware", "District of Columbia", "Florida", "Georgia",
        "Hawaii", "Idaho", "Illinois", "Indiana", "Iowa", "Kansas", "Kentucky",
        "Louisiana", "Maine", "Maryland", "Massachusetts", "Michigan", "Minnesota",
        "Mississippi", "Missouri", "Montana", "Nebraska", "Nevada", "New Hampshire",
        "New Jersey", "New Mexico", "New York", "North Carolina", "North Dakota",
        "Ohio", "Oklahoma", "Oregon", "Pennsylvania", "Rhode Island", "South Carolina",
        "South Dakota", "Tennessee", "Texas", "Utah", "Vermont", "Virginia",
        "Washington", "West Virginia", "Wisconsin", "Wyoming",
    ]

    private func formatSalary(_ value: Int) -> String {
        if value >= 1000 {
            return "$\(value / 1000)k"
        }
        return "$\(value)"
    }
}
