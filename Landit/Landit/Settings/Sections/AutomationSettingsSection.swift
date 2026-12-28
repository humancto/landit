import SwiftUI

struct AutomationSettingsSection: View {
    @AppStorage(AutomationConsent.discoveryKey) private var scheduledSearch = false
    @AppStorage(AutomationConsent.scoringKey) private var scoringProvider = ""
    @State private var profile: UserProfile?
    @State private var loadFailed = false

    var body: some View {
        let scheduler = BackgroundScheduler.shared
        let provider = AIProviderRouter.shared.resolve(feature: .scoring).provider
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("While Landit is open").font(.landitSectionHeader)
            if let profile {
                let roles = profile.searchQueries.value.isEmpty ? profile.targetRoles.value : profile.searchQueries.value
                let criteria = (roles + profile.searchLocations.value).joined(separator: " · ")
                Toggle("Search every \(max(1, profile.discoverIntervalHours)) hours", isOn: $scheduledSearch)
                    .disabled(!scheduledSearch && roles.isEmpty)
                Text(roles.isEmpty ? "Add target roles to your profile first." : criteria).fontWeight(.medium)
                Text("Searches use your profile, including saved company boards. Job sites can receive roles and locations. Himalayas also needs scheduled access in Find jobs. Saved search presets don’t run automatically.")
                lastRun(scheduler.lastDiscoveryRun, active: scheduler.isDiscoveryRunning)
                Divider()
                let approved = scoringProvider == provider.rawValue
                Toggle("Score jobs with \(provider.displayName) every \(max(5, profile.scoreIntervalMinutes)) minutes",
                       isOn: Binding(get: { approved }, set: { scoringProvider = $0 ? provider.rawValue : "" }))
                    .disabled(!approved && !AIProviderRouter.shared.isConfigured(provider))
                Text("Scoring sends eligible job descriptions, preferences, skills and up to 4,000 characters of résumé text to \(provider.isLocal ? "the local server" : provider.displayName). Examples and Himalayas jobs are excluded.")
                if !approved && !scoringProvider.isEmpty {
                    HStack {
                        Text("Paused because your scoring provider changed.")
                        Button("Remove previous permission") { scoringProvider = "" }
                    }
                } else if !AIProviderRouter.shared.isConfigured(provider) {
                    Text("Set up a provider under AI to enable scoring.")
                }
                lastRun(scheduler.lastScoringRun, active: scheduler.isScoringRunning)
            } else {
                Text(loadFailed ? "Couldn’t read your profile. Reopen Settings to try again." : "Loading your profile…")
            }
            Divider()
            Text("Follow-ups are checked locally every 30 minutes. Turning off a schedule stops future runs. A request already in progress may finish.")
        }
        .font(.landitBody)
        .foregroundStyle(Color.landitTextPrimary)
        .toggleStyle(.switch)
        .fixedSize(horizontal: false, vertical: true)
        .landitCard()
        .task {
            do {
                profile = try await ProfileStore(database: AppDatabase.shared).fetch()
                loadFailed = profile == nil
            } catch { loadFailed = true }
        }
    }

    @ViewBuilder private func lastRun(_ date: Date?, active: Bool) -> some View {
        if active {
            ProgressView("Running").controlSize(.small)
        } else if let date {
            Text("Last run \(date, style: .relative) ago").foregroundStyle(Color.landitTextSecondary)
        }
    }
}
