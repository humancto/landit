import SwiftUI

@MainActor @Observable
final class SourcesConfigViewModel {
    static let shared = SourcesConfigViewModel()

    var selectedCompanies: [CompanySlug] = [] {
        didSet {
            guard !loadingBoards, selectedCompanies != oldValue else { return }
            // Adding a board never silently opts it into background requests.
            scheduleSelectedBoards = false
        }
    }
    private var loadingBoards = false
    var scheduleSelectedBoards = false {
        didSet {
            CompanyBoardPreferences.save(selectedCompanies, scheduled: scheduleSelectedBoards, to: preferences)
        }
    }
    private(set) var indeedSearchURL: URL?
    var searchQueries: String = ""
    var roleDraft = ""
    var locationDraft = ""
    let library: SavedSearchLibrary
    private var activeRun: UUID?
    private(set) var completedSources = 0
    private(set) var totalSources = 0
    private(set) var lastRoles = ""
    var locations: String = ""
    var customCareerPages: String = ""
    var resultsPerQuery: Double = 50
    var distanceMiles: Double = 50
    var remoteOnly: Bool = false
    var isRunning: Bool = false
    var lastResult: DiscoveryResult?
    var errorMessage: String?
    var statusMessage: String = ""
    enum CredentialStatus { case missing, ready, unavailable }
    private(set) var adzunaStatus = CredentialStatus.missing
    private(set) var serpApiKeyStatus = CredentialStatus.missing
    var hasAdzunaKeys: Bool { adzunaStatus == .ready }
    var hasSerpApiKey: Bool { serpApiKeyStatus == .ready }
    /// User-controlled toggle for SerpAPI. Off by default — each enabled run
    /// costs them 1 credit against the 250/month free tier. We never run
    /// SerpAPI unless the user explicitly turns this on AND has a key saved.
    var serpApiEnabled: Bool = false
    var serpApiUsage: SerpApiUsageTracker.UsageSnapshot?
    private let preferences: UserDefaults
    var selection: DiscoverySources {
        didSet { selection.save(to: preferences) }
    }

    init(defaults: UserDefaults = .standard) {
        preferences = defaults
        library = SavedSearchLibrary(defaults: defaults)
        selection = DiscoverySources(defaults: defaults)
        if let saved = CompanyBoardPreferences.load(from: defaults, scheduled: false) {
            loadingBoards = true
            selectedCompanies = CompanyBoardPreferences.resolve(saved)
            loadingBoards = false
            scheduleSelectedBoards = CompanyBoardPreferences.load(from: defaults, scheduled: true) != nil
        }
    }
    var jobSpyAvailable = false
    var lastRunTimestamp: Date?
    private var hasLoaded = false

    var greenhouseSlugs: [String] {
        selectedCompanies.filter { $0.platform == .greenhouse }.map(\.slug)
    }
    var leverSlugs: [String] {
        selectedCompanies.filter { $0.platform == .lever }.map(\.slug)
    }
    var ashbySlugs: [String] {
        selectedCompanies.filter { $0.platform == .ashby }.map(\.slug)
    }

    func buildConfig() -> DiscoveryConfig {
        DiscoveryConfig(
            queries: roles,
            locations: places,
            distanceMiles: Int(distanceMiles),
            resultsPerQuery: Int(resultsPerQuery),
            remoteOnly: remoteOnly,
            greenhouseSlugs: greenhouseSlugs,
            leverSlugs: leverSlugs,
            ashbySlugs: ashbySlugs,
            customCareerPages: customCareerPages.split(separator: "\n").map(String.init).filter { !$0.isEmpty },
            roleKeywords: roles
        )
    }

    /// Load the tech company starter pack so first-run users get
    /// immediate results without having to discover the typeahead.
    func loadStarterPack() {
        let pack = CompanyStarterPack.resolveTopTech()
        // Merge — don't duplicate
        let ids = Set(selectedCompanies.map(\.id))
        selectedCompanies += pack.filter { !ids.contains($0.id) }
    }

    func checkCredentials(in keychain: any KeychainServiceProtocol = KeychainService()) {
        do {
            adzunaStatus = try AdzunaCredentials.load(from: keychain) == nil ? .missing : .ready
        } catch {
            adzunaStatus = .unavailable
        }
        do {
            let key = try keychain.get("serpapi_key")
            serpApiKeyStatus = key?.isEmpty == false ? .ready : .missing
        } catch {
            serpApiKeyStatus = .unavailable
        }
    }

    func checkSourceStatuses() async {
        checkCredentials()

        // Load the usage snapshot so the UI can show "47 / 240 this month".
        serpApiUsage = await SerpApiUsageTracker.shared.snapshot()

        // Persisted enable toggle — default off so users never accidentally
        // burn credits just by installing the app.
        serpApiEnabled = preferences.bool(forKey: "landit.serpapi.enabled")
    }

    func refreshDiscoveryStatus() async {
        let ready = await selection.jobSpyReady()
        guard !Task.isCancelled else { return }
        jobSpyAvailable = ready
    }

    /// Persist the enable toggle. Called from the SerpAPI card.
    func setSerpApiEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        serpApiEnabled = enabled
        defaults.set(enabled, forKey: "landit.serpapi.enabled")
    }

    func saveSerpApiKey(_ key: String, in storage: any KeychainServiceProtocol = KeychainService()) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SourceCredentialError.incomplete }
        try storage.set(trimmed, key: "serpapi_key")
        serpApiKeyStatus = .ready
    }

    func removeSerpApiKey(from storage: any KeychainServiceProtocol = KeychainService(),
                          defaults: UserDefaults = .standard) throws {
        // Stop spending credits even if macOS declines the removal.
        setSerpApiEnabled(false, defaults: defaults)
        try storage.removeAndVerify("serpapi_key")
        serpApiKeyStatus = .missing
    }

    func saveAdzunaKeys(appId: String, appKey: String,
                        in storage: any KeychainServiceProtocol = KeychainService()) throws {
        let pair = AdzunaCredentials(
            appId: appId.trimmingCharacters(in: .whitespacesAndNewlines),
            appKey: appKey.trimmingCharacters(in: .whitespacesAndNewlines))
        try pair.save(to: storage)
        adzunaStatus = .ready
    }

    func removeAdzunaKeys(from storage: any KeychainServiceProtocol = KeychainService()) throws {
        do {
            try AdzunaCredentials.remove(from: storage)
            adzunaStatus = .missing
        } catch {
            adzunaStatus = .unavailable
            throw error
        }
    }

    /// Refresh only the usage snapshot. Cheap — call after each Discovery run
    /// so the meter updates live.
    func refreshSerpApiUsage() async {
        serpApiUsage = await SerpApiUsageTracker.shared.snapshot()
    }

    func loadFromProfile() async {
        guard !hasLoaded else { return }
        let profileStore = ProfileStore(database: AppDatabase.shared)
        guard let profile = try? await profileStore.fetch(), !hasLoaded else { return }
        hasLoaded = true
        if selectedCompanies.isEmpty, CompanyBoardPreferences.load(from: preferences, scheduled: false) == nil {
            loadingBoards = true
            selectedCompanies = CompanyBoardPreferences.resolve([
                "greenhouse": profile.greenhouseSlugs.value, "lever": profile.leverSlugs.value
            ])
            loadingBoards = false
        }
        if searchQueries.isEmpty && roleDraft.isEmpty {
            searchQueries = profile.searchQueries.asLines
        }
        // Fall back to target roles from profile (set during onboarding)
        if searchQueries.isEmpty && roleDraft.isEmpty {
            searchQueries = profile.targetRoles.asLines
        }
        if locations.isEmpty && locationDraft.isEmpty {
            locations = profile.searchLocations.asLines
            remoteOnly = profile.remoteOnly
        }
        if customCareerPages.isEmpty { customCareerPages = profile.customCareerPages.asLines }
    }

    func runDiscovery() async {
        guard !isRunning else { return }
        guard !RestoreCoordinator.shared.isRestoring else {
            errorMessage = "A restore is in progress."
            return
        }
        guard (1...QueryExpander.maxUserQueries).contains(roles.count) else {
            errorMessage = "Choose one to five roles to start a search."
            return
        }
        let runID = UUID()
        activeRun = runID
        completedSources = 0
        totalSources = 0
        isRunning = true
        errorMessage = nil
        lastResult = nil
        lastRunTimestamp = nil
        lastRoles = roles.joined(separator: ", ")
        searchQueries = roles.joined(separator: "\n")
        locations = places.joined(separator: "\n")
        roleDraft = ""
        locationDraft = ""
        statusMessage = "Building sources..."

        let config = buildConfig()
        indeedSearchURL = IndeedSource.browserURL(for: config)
        let db = AppDatabase.shared
        let store = ApplicationStore(database: db)

        let selected = selection
        jobSpyAvailable = await selected.jobSpyReady()
        var sources = selected.keyless(config: config, scheduled: false, jobSpyReady: jobSpyAvailable)

        // Adzuna (if API credentials are in keychain)
        let keychain = KeychainService()
        if let pair = try? AdzunaCredentials.load(from: keychain) {
            sources.append(AdzunaSource(appId: pair.appId, appKey: pair.appKey))
        }

        // SerpAPI Google Jobs — BYOK, opt-in toggle AND key must be present.
        // One call per Discovery run (no query/location fan-out). Source
        // handles its own quota enforcement via SerpApiUsageTracker, and
        // will throw BlockReason if any cap would be violated.
        if serpApiEnabled,
           let serpKey = try? keychain.get("serpapi_key"),
           !serpKey.isEmpty {
            sources.append(SerpApiGoogleJobsSource(apiKey: serpKey))
        }

        statusMessage = "Searching \(sources.count) sources..."

        // Get profile for scoring (optional)
        let profileStore = ProfileStore(database: db)
        let profile = try? await profileStore.fetch()

        // Create pipeline (no scorer for now — just discover)
        let pipeline = DiscoveryPipeline(
            sources: sources,
            scorer: nil,
            store: store,
            profile: profile ?? UserProfile(
                firstName: "", lastName: "", email: "", phone: "",
                location: "", linkedinUrl: "", githubUrl: "", portfolioUrl: "",
                currentRole: "", experienceYears: 0, targetRoles: JSONStringArray(),
                skillsPrimary: JSONStringArray(), skillsSecondary: JSONStringArray(),
                idealJobDescription: "", resumePath: "", resumeText: "",
                minMatchScore: 50, remoteOnly: false, preferredLocations: JSONStringArray(),
                excludedCompanies: JSONStringArray(), favoriteCompanies: JSONStringArray(), commonAnswers: "{}",
                greenhouseSlugs: JSONStringArray(), leverSlugs: JSONStringArray(), customCareerPages: JSONStringArray(),
                searchQueries: JSONStringArray(), searchLocations: JSONStringArray(), searchDistanceMiles: 50,
                searchResultsPerQuery: 25, searchSalaryMin: 0,
                discoverIntervalHours: 6, scoreIntervalMinutes: 30, scheduleEnabled: false,
                maxApplicationsPerDay: 20, minDelaySeconds: 2, maxDelaySeconds: 10,
                workAuthorization: "us_citizen"
            )
        )

        totalSources = sources.count
        statusMessage = "Searching \(totalSources) sources…"
        let result = await pipeline.run(config: config) { sourceResult in
            Task { @MainActor [weak self] in
                guard let self, self.activeRun == runID else { return }
                self.completedSources += 1
                self.statusMessage = "\(self.completedSources) of \(self.totalSources) sources checked"
            }
        }
        activeRun = nil
        completedSources = totalSources
        lastResult = result
        lastRunTimestamp = Date()

        if result.saveErrors > 0 {
            errorMessage = "\(result.saveErrors) jobs could not be saved. Check available storage and try again."
        }
        statusMessage = "\(result.saved) new jobs saved"

        // Refresh SerpAPI usage meter so the user sees the credit decrement.
        await refreshSerpApiUsage()

        isRunning = false
    }
}

struct SourcesConfigView: View {
    @Bindable private var viewModel = SourcesConfigViewModel.shared
    @State private var serpApiKeyInput: String = ""
    @State private var replacingSerpApiKey = false
    @State private var serpApiSaveStatus: String = ""
    @State private var adzunaAppIdInput: String = ""
    @State private var adzunaAppKeyInput: String = ""
    @State private var adzunaSaveStatus: String = ""
    @State private var naming = false
    @State private var name = ""
    @State private var saveError: String?
    @State private var removing: SavedJobSearch?
    @State private var detailsExpanded = false

    // MARK: - SerpAPI status helpers

    /// Status pill shown in the sources card row.
    /// - No key: `.needsKey` (orange)
    /// - Key but disabled toggle: `.needsConfig` (yellow)
    /// - Key + enabled: `.active` (green)
    private var serpApiStatus: SourceStatus {
        if viewModel.serpApiKeyStatus == .unavailable { return .needsConfig }
        if !viewModel.hasSerpApiKey { return .needsKey }
        if !viewModel.serpApiEnabled { return .needsConfig }
        return .active
    }

    private var serpApiHint: String {
        if viewModel.serpApiKeyStatus == .unavailable { return "Check Keychain access" }
        if !viewModel.hasSerpApiKey {
            return "Bring your own key — serpapi.com (250 free/month)"
        }
        if !viewModel.serpApiEnabled {
            return "Key saved — toggle on below to enable"
        }
        if let usage = viewModel.serpApiUsage {
            return "\(usage.monthlyUsed)/\(usage.monthlyCap) this month · 1 call per Discovery run"
        }
        return "Active — 1 call per Discovery run"
    }

    /// Inline setup / key input / quota meter card. Mirrors the Greenhouse
    /// and Lever config UX — right where the user is already looking, no
    /// hunt through Settings.
    @ViewBuilder
    private var serpApiSetupCard: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitBlue)
                Text("Google Jobs via SerpAPI")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                if viewModel.hasSerpApiKey {
                    Toggle("", isOn: Binding(
                        get: { viewModel.serpApiEnabled },
                        set: { viewModel.setSerpApiEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                }
            }

            Text("Google Jobs aggregates LinkedIn, Indeed, ZipRecruiter, Glassdoor, and company career pages in a single call. Free tier is 250 searches/month — Landit spends exactly 1 per Discovery run and caps you at 240 for safety.")
                .font(.system(size: 11))
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)

            // Key input — shown when no key saved, OR as a "change key"
            // affordance when one exists.
            if viewModel.serpApiKeyStatus == .unavailable {
                Button("Check Keychain again") {
                    viewModel.checkCredentials()
                    serpApiSaveStatus = ""
                }
            } else if !viewModel.hasSerpApiKey || replacingSerpApiKey {
                HStack(spacing: LanditSpacing.sm) {
                    SecureField("Paste your SerpAPI key", text: $serpApiKeyInput)
                        .privacySensitive()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    Button("Save") {
                        do {
                            try viewModel.saveSerpApiKey(serpApiKeyInput)
                            serpApiKeyInput = ""
                            replacingSerpApiKey = false
                            serpApiSaveStatus = ""
                        } catch {
                            serpApiSaveStatus = "Couldn’t save the key. Check Keychain access and try again."
                        }
                    }
                    .buttonStyle(LanditSecondaryButtonStyle())
                    .disabled(serpApiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if replacingSerpApiKey {
                        Button("Cancel") {
                            replacingSerpApiKey = false
                            serpApiKeyInput = ""
                            serpApiSaveStatus = ""
                        }
                    }

                    Link(destination: URL(string: "https://serpapi.com/manage-api-key")!) {
                        HStack(spacing: 3) {
                            Text("Get key")
                            Image(systemName: "arrow.up.right.square")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.landitBlue)
                    }
                }
            } else {
                // Usage meter + change key affordance
                if let usage = viewModel.serpApiUsage {
                    serpApiUsageMeter(usage)
                }
                HStack(spacing: LanditSpacing.sm) {
                    Button("Replace key") {
                        replacingSerpApiKey = true
                        serpApiSaveStatus = ""
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.landitTextTertiary)
                    Button("Remove key", role: .destructive) {
                        do {
                            try viewModel.removeSerpApiKey()
                            serpApiSaveStatus = ""
                        } catch {
                            serpApiSaveStatus = "Search is off. Couldn’t verify key removal. Try again."
                        }
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.landitRed)
                    Spacer()
                    Link(destination: URL(string: "https://serpapi.com/dashboard")!) {
                        HStack(spacing: 3) {
                            Text("SerpAPI dashboard")
                            Image(systemName: "arrow.up.right.square")
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(Color.landitTextTertiary)
                    }
                }
            }
            if !serpApiSaveStatus.isEmpty {
                Text(serpApiSaveStatus).font(.caption).foregroundStyle(Color.landitRed)
            }
        }
        .padding(LanditSpacing.md)
        .background(Color.landitCard.opacity(0.5))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(Color.landitBorder, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
    }

    // MARK: - Adzuna Setup Card

    private var adzunaSetupCard: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitOrange)
                Text("Adzuna")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                if viewModel.hasAdzunaKeys {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitGreen)
                }
            }

            Text("Adzuna indexes millions of jobs from thousands of sources. Free API keys at developer.adzuna.com — 250 calls/month on the free tier.")
                .font(.system(size: 11))
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.adzunaStatus == .missing {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    SecureField("App ID", text: $adzunaAppIdInput)
                        .privacySensitive()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    HStack(spacing: LanditSpacing.sm) {
                        SecureField("App Key", text: $adzunaAppKeyInput)
                            .privacySensitive()
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Button("Save") {
                            do {
                                try viewModel.saveAdzunaKeys(appId: adzunaAppIdInput, appKey: adzunaAppKeyInput)
                                adzunaAppIdInput = ""
                                adzunaAppKeyInput = ""
                                adzunaSaveStatus = ""
                            } catch {
                                adzunaSaveStatus = "Couldn’t save the credentials. Check Keychain access and try again."
                            }
                        }
                        .buttonStyle(LanditSecondaryButtonStyle())
                        .disabled(
                            adzunaAppIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                            adzunaAppKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                    }
                    Link(destination: URL(string: "https://developer.adzuna.com/signup")!) {
                        HStack(spacing: 3) {
                            Text("Get free API keys")
                            Image(systemName: "arrow.up.right.square")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.landitBlue)
                    }
                }
            } else {
                HStack(spacing: LanditSpacing.sm) {
                    if viewModel.hasAdzunaKeys {
                        Text("API keys configured")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.landitGreen)
                    } else {
                        Text("Credentials incomplete or unavailable").font(.caption)
                        Button("Retry") {
                            viewModel.checkCredentials()
                            adzunaSaveStatus = ""
                        }
                    }
                    Spacer()
                    Button("Remove Keys", role: .destructive) {
                        do {
                            try viewModel.removeAdzunaKeys()
                            adzunaSaveStatus = ""
                        } catch {
                            adzunaSaveStatus = "Couldn’t verify removal. Check Keychain access and try again."
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.landitRed)
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }
            if !adzunaSaveStatus.isEmpty {
                Text(adzunaSaveStatus).font(.caption).foregroundStyle(Color.landitRed)
            }
        }
        .padding(LanditSpacing.md)
        .background(Color.landitCard.opacity(0.5))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(Color.landitBorder, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
    }

    /// Usage bar: `███████░░░ 47 / 240 this month`
    /// Green < 60%, yellow 60-85%, red > 85%.
    private func serpApiUsageMeter(_ usage: SerpApiUsageTracker.UsageSnapshot) -> some View {
        let pct = usage.monthlyPercent
        let barColor: Color = pct < 0.6 ? .landitGreen : (pct < 0.85 ? .landitYellow : .landitRed)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("\(usage.monthlyUsed) / \(usage.monthlyCap)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.landitTextPrimary)
                Text("this month")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitTextTertiary)
                Spacer()
                Text("\(usage.dailyUsed) / \(usage.dailyCap) today")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.landitTextTertiary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.landitBorder.opacity(0.5))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(barColor)
                        .frame(width: max(0, min(geo.size.width, geo.size.width * pct)))
                }
            }
            .frame(height: 5)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Find jobs").font(.largeTitle.bold())
                    Spacer()
                    savedMenu
                }
                queryCard
                if let problem = viewModel.errorMessage {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.landitRed)
                }
                if let result = viewModel.lastResult { results(result) }
                VStack(alignment: .leading, spacing: 12) {
                    DisclosureGroup {
                        searchProviders.padding(.top, 10)
                        Text("Scheduled searches also need permission under Settings → Automation.")
                            .font(.callout).foregroundStyle(Color.landitTextSecondary)
                    } label: {
                        Text("Search sources").font(.headline)
                    }
                    if usingHimalayas {
                        HStack {
                            Link("Remote jobs from Himalayas", destination: URL(string: "https://himalayas.app/")!)
                                .foregroundStyle(Color.routeAccent)
                            let filters = viewModel.selection.himalayas
                            Text([filters.country.isEmpty ? "Worldwide only" : HimalayasSettings.displayName(filters.country),
                                  filters.seniority, "Up to \(min(Int(viewModel.resultsPerQuery), filters.pages * 20)) per role"]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.callout).foregroundStyle(Color.landitTextSecondary)
                        }
                    }
                    Text(sourceSummary)
                        .font(.callout).foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    DisclosureGroup("Source status and API keys") {
                        VStack(alignment: .leading, spacing: 10) {
                        sourceStatusRow(name: "RemoteOK", icon: "wifi", status: .active, hint: "Always on — remote job listings via API")
                        sourceStatusRow(name: "Hacker News", icon: "text.bubble", status: .active, hint: "Always on — Who's Hiring threads via API")
                        sourceStatusRow(name: "Greenhouse", icon: "leaf",
                                        status: viewModel.greenhouseSlugs.isEmpty ? .needsConfig : .active,
                                        hint: viewModel.greenhouseSlugs.isEmpty ? "Choose companies below" : "\(viewModel.greenhouseSlugs.count) companies selected")
                        sourceStatusRow(name: "Lever", icon: "gearshape",
                                        status: viewModel.leverSlugs.isEmpty ? .needsConfig : .active,
                                        hint: viewModel.leverSlugs.isEmpty ? "Choose companies below" : "\(viewModel.leverSlugs.count) companies selected")
                        sourceStatusRow(name: "Ashby", icon: "star",
                                        status: viewModel.ashbySlugs.isEmpty ? .needsConfig : .active,
                                        hint: viewModel.ashbySlugs.isEmpty ? "Choose companies below" : "\(viewModel.ashbySlugs.count) companies selected")
                        sourceStatusRow(name: "Adzuna", icon: "magnifyingglass",
                                        status: viewModel.adzunaStatus == .unavailable ? .needsConfig : (viewModel.hasAdzunaKeys ? .active : .needsKey),
                                        hint: viewModel.adzunaStatus == .unavailable ? "Check Keychain access" :
                                            (viewModel.hasAdzunaKeys ? "API keys configured" : "Free API key — developer.adzuna.com"))
                        sourceStatusRow(name: "Google Jobs", icon: "sparkles.rectangle.stack",
                                        status: serpApiStatus,
                                        hint: serpApiHint)
                        sourceStatusRow(name: "Career Pages", icon: "globe",
                                        status: viewModel.customCareerPages.isEmpty ? .needsConfig : .active,
                                        hint: viewModel.customCareerPages.isEmpty ? "Add URLs below" : "\(viewModel.customCareerPages.split(separator: "\n").count) pages")
                            serpApiSetupCard
                            adzunaSetupCard
                        }
                        .padding(.top, 12)
                    }
                }
                .landitCard().disabled(viewModel.isRunning)

                DisclosureGroup("Company boards and career pages (\(viewModel.selectedCompanies.count) boards)") {
                    VStack(alignment: .leading, spacing: 12) {
                        CompanyTypeaheadField(selectedCompanies: $viewModel.selectedCompanies)
                        if viewModel.selectedCompanies.isEmpty {
                            Button("Add the tech company starter list") { viewModel.loadStarterPack() }
                        } else {
                            Button("Clear board selection") { viewModel.selectedCompanies = [] }
                            Toggle("Use these boards in scheduled searches", isOn: $viewModel.scheduleSelectedBoards)
                            Text("Saved on this Mac. Changing boards turns this option off. Scheduled searches use your profile roles and locations.")
                                .font(.landitCaption).foregroundStyle(Color.landitTextSecondary)
                        }
                        configField(label: "Career page links, one per line", placeholder: "https://example.com/careers", text: $viewModel.customCareerPages)
                    }
                    .padding(.top, 10)
                }
                .landitCard().disabled(viewModel.isRunning)
            }
            .padding(24)
            .frame(maxWidth: 1160).frame(maxWidth: .infinity)
        }
        .task {
            await viewModel.loadFromProfile()
            await viewModel.checkSourceStatuses()
        }
        .sheet(isPresented: $naming) { saveSheet }
        .alert("Delete saved search?", isPresented: Binding(get: { removing != nil },
                                                           set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("Delete search", role: .destructive) {
                do { try viewModel.library.remove(id: item.id) }
                catch { viewModel.errorMessage = "Couldn’t remove this saved search." }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text("Removing “\(item.name)” keeps the jobs you’ve already found.") }
        .onDisappear {
            replacingSerpApiKey = false
            serpApiKeyInput = ""
            adzunaAppIdInput = ""
            adzunaAppKeyInput = ""
            serpApiSaveStatus = ""
            adzunaSaveStatus = ""
        }
    }

    private var savedMenu: some View {
        HStack {
            if !viewModel.library.items.isEmpty {
                Menu("Saved searches") {
                    ForEach(viewModel.library.items) { item in
                        Button(item.name) { viewModel.restoreSearch(item) }
                    }
                    Divider()
                    Menu("Delete saved search") {
                        ForEach(viewModel.library.items) { item in Button(item.name) { removing = item } }
                    }
                }.fixedSize()
            }
            Button {
                name = String(viewModel.roles.joined(separator: ", ").prefix(64))
                saveError = nil
                naming = true
            } label: {
                Label("Save search", systemImage: "bookmark")
            }
            .buttonStyle(LanditSecondaryButtonStyle(color: .routeAccent))
            .disabled(!canSearch)
        }.disabled(viewModel.isRunning)
    }

    private var saveSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save search").font(.title2.bold())
            TextField("Search name", text: $name).textFieldStyle(.roundedBorder)
            Text("Saves roles, locations, limits and remote filters on this Mac. Sources, schedules and company boards stay as you’ve set them.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Color.landitTextSecondary)
            if let saveError { Text(saveError).foregroundStyle(Color.landitRed) }
            HStack {
                Spacer()
                Button("Cancel") { naming = false }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        try viewModel.library.add(viewModel.savedSearch(name: name))
                        naming = false
                    } catch { saveError = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 370).padding(24)
    }

    private var canSearch: Bool {
        (1...QueryExpander.maxUserQueries).contains(viewModel.roles.count)
    }

    private var queryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                RoleTypeaheadField(selectedRoles: $viewModel.searchQueries, query: $viewModel.roleDraft)
                    .frame(maxWidth: .infinity)
                LocationTypeaheadField(selectedLocations: $viewModel.locations, draft: $viewModel.locationDraft)
                    .frame(maxWidth: .infinity)
            }
            if viewModel.roles.count > QueryExpander.maxUserQueries {
                Text("Choose up to five roles per search.").foregroundStyle(Color.landitOrange)
            }
            HStack(spacing: 16) {
                Toggle("Remote only", isOn: $viewModel.remoteOnly)
                    .toggleStyle(.switch).controlSize(.small)
                DisclosureGroup("Search limits", isExpanded: $detailsExpanded) { EmptyView() }
                    .fixedSize()
                Spacer()
                if viewModel.isRunning {
                    ProgressView().controlSize(.small)
                    Text(viewModel.statusMessage).font(.callout).lineLimit(2)
                }
                Button { Task { await viewModel.runDiscovery() } } label: {
                    Label(viewModel.isRunning ? "Searching…" : "Search jobs", systemImage: "magnifyingglass")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(LanditPrimaryButtonStyle(color: .routeAccent))
                .disabled(!canSearch)
                .help("Search jobs (⌘Return)")
            }
            if detailsExpanded {
                HStack(spacing: 24) {
                    VStack(alignment: .leading) {
                        Text("Up to \(Int(viewModel.resultsPerQuery)) results per query")
                        Slider(value: $viewModel.resultsPerQuery, in: 5...100, step: 5)
                            .accessibilityLabel("Results per query")
                    }
                    VStack(alignment: .leading) {
                        Text("Within \(Int(viewModel.distanceMiles)) miles")
                        Slider(value: $viewModel.distanceMiles, in: 5...200, step: 5)
                            .accessibilityLabel("Search radius")
                    }.disabled(viewModel.remoteOnly)
                }
                .font(.callout)
            }
        }
        .disabled(viewModel.isRunning)
        .landitCard(padding: 18)
    }

    private func results(_ result: DiscoveryResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.saved == 0 ? "No new jobs saved" : "\(result.saved) new \(result.saved == 1 ? "job" : "jobs") saved")
                        .font(.title2.weight(.semibold))
                    Text(viewModel.lastRoles).lineLimit(1).foregroundStyle(Color.landitTextSecondary)
                }
                Spacer()
                Button("View my jobs") { AppState.shared.showJobs() }
                    .buttonStyle(LanditSecondaryButtonStyle(color: .routeAccent))
            }
            if result.sourceResults.contains(where: {
                $0.sourceName == "Indeed" && ($0.status.isFailure || $0.status == .partial)
            }), let url = viewModel.indeedSearchURL {
                Link("Open the first search on Indeed in your browser", destination: url)
                    .help("Sends the first role and location to Indeed when opened.")
            }
            if result.failedSources.count > 0 || result.sourceResults.contains(where: { $0.status == .partial }) {
                Label("Some sources returned incomplete results. See the search details below.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(Color.landitOrange)
            } else if result.saved == 0 {
                Text(result.total == 0 ? "Try a broader role or a nearby city." : "Jobs may already be in your list or outside your filters.")
                    .foregroundStyle(Color.landitTextSecondary)
            }
            DisclosureGroup("Search details · \(result.total) found across \(result.sourceResults.count) sources") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(result.sourceResults.sorted(by: { $0.jobCount > $1.jobCount }), id: \.sourceName) { source in
                        HStack {
                            Text(source.sourceName).font(.body.weight(.medium))
                            Text("\(source.jobCount)").monospacedDigit()
                            Spacer()
                            if source.sourceName == "Himalayas", source.jobCount > 0 {
                                Button("View Himalayas jobs") { AppState.shared.showJobs(platform: "himalayas") }
                            }
                            Text(source.status.displayName).foregroundStyle(Color.landitTextSecondary)
                        }
                        if let message = source.errorMessage {
                            Text(message).font(.callout).foregroundStyle(Color.landitOrange).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Divider()
                    filterFunnel(result.funnel)
                }.padding(.top, 12)
            }
        }.landitCard()
    }

    private func configField(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text(label)
                .font(.landitSmall)
                .foregroundStyle(Color.landitTextSecondary)
            TextEditor(text: text)
                .font(.landitMono)
                .foregroundStyle(Color.landitTextPrimary)
                .scrollContentBackground(.hidden)
                .padding(LanditSpacing.sm)
                .background(Color.landitInput)
                .cornerRadius(LanditRadius.md)
                .frame(height: 60)
                .overlay(alignment: .topLeading) {
                    if text.wrappedValue.isEmpty {
                        Text(placeholder)
                            .font(.landitMono)
                            .foregroundStyle(Color.landitTextTertiary)
                            .padding(LanditSpacing.md)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var usingHimalayas: Bool {
        viewModel.selection.himalayas.active(for: viewModel.buildConfig(), scheduled: false)
    }

    private var usingNativeSources: Bool {
        viewModel.selection.usesNativeSources(config: viewModel.buildConfig(), scheduled: false,
                                              jobSpyReady: viewModel.jobSpyAvailable)
    }

    private var sourceSummary: String {
        var names = ["RemoteOK", "Hacker News"]
        if viewModel.selection.jobSpy && viewModel.jobSpyAvailable { names.append("JobSpy") }
        if usingNativeSources { names += ["Indeed", "LinkedIn"] }
        if viewModel.hasAdzunaKeys { names.append("Adzuna") }
        if viewModel.serpApiEnabled && viewModel.hasSerpApiKey { names.append("Google Jobs") }
        return names.joined(separator: "  ·  ")
    }

    private var searchProviders: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HimalayasControls(settings: $viewModel.selection.himalayas, active: usingHimalayas)
            Divider()
            Toggle("JobSpy · Indeed and LinkedIn", isOn: $viewModel.selection.jobSpy)
            if viewModel.selection.jobSpy {
                Text(viewModel.jobSpyAvailable
                     ? "Ready. Results are merged with other sources and duplicates are removed."
                     : "Optional. To enable JobSpy, install Python 3 and run pip3 install python-jobspy==1.1.82.")
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if usingNativeSources {
                Text("Using the built-in Indeed and LinkedIn searches.")
            }
        }
        .font(.landitCaption)
        .foregroundStyle(Color.landitTextSecondary)
        .toggleStyle(.switch)
        .controlSize(.small)
        .disabled(viewModel.isRunning)

    }

    private enum SourceStatus {
        case active, needsConfig, needsKey

        var color: Color {
            switch self {
            case .active: return .landitGreen
            case .needsConfig: return .landitYellow
            case .needsKey: return .landitTextSecondary
            }
        }

        var label: String {
            switch self {
            case .active: return "Active"
            case .needsConfig: return "Needs Setup"
            case .needsKey: return "Optional"
            }
        }
    }

    private func sourceStatusRow(name: String, icon: String, status: SourceStatus, hint: String) -> some View {
        HStack(spacing: LanditSpacing.md) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(status.color)
                .frame(width: 20)
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.landitTextPrimary)
                .frame(width: 100, alignment: .leading)
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(Color.landitTextSecondary)
                .lineLimit(1)
            Spacer()
            Text(status.label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(status.color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(status.color.opacity(0.1))
                .clipShape(Capsule())
        }
        .padding(.vertical, 4)
    }

    private func filterFunnel(_ funnel: DiscoveryFunnel) -> some View {
        VStack(spacing: 6) {
            funnelRow(label: "Raw from sources", count: funnel.raw, dropped: 0, color: .landitBlue)
            funnelRow(label: "After dedup", count: funnel.afterDedup, dropped: funnel.droppedByDedup, color: .landitPurple)
            funnelRow(label: "After location filter", count: funnel.afterLocation, dropped: funnel.droppedByLocation, color: .landitYellow)
            funnelRow(label: "After visa filter", count: funnel.afterVisa, dropped: funnel.droppedByVisa, color: .landitOrange)
            funnelRow(label: "New (not already seen)", count: funnel.afterSeen, dropped: funnel.droppedBySeen, color: .landitGreen)
        }
    }

    private func funnelRow(label: String, count: Int, dropped: Int, color: Color) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)
                .frame(width: 180, alignment: .leading)
            Text("\(count)")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.landitTextPrimary)
                .frame(width: 50, alignment: .trailing)
            if dropped > 0 {
                Text("− \(dropped)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.landitRed.opacity(0.8))
            }
            Spacer()
        }
    }

}
