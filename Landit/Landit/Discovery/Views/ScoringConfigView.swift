import SwiftUI

@MainActor @Observable
final class ScoringConfigViewModel {
    static let shared = ScoringConfigViewModel()

    var minMatchScore: Int = 50
    var isScoringUnscoredJobs = false
    var scoringProgress: String = ""
    var scoredCount = 0
    var totalToScore = 0
    var scoringTask: Task<Void, Never>?

    private init() {}

    /// The provider currently routed to scoring (resolved from the router).
    /// Read-only here — users change it in Settings, not from this screen.
    var resolvedProvider: AIProvider {
        AIProviderRouter.shared.resolve(feature: .scoring).provider
    }

    var resolvedModelName: String {
        AIProviderRouter.shared.resolve(feature: .scoring).model.name
    }

    var hasKeyForResolved: Bool {
        AIProviderRouter.shared.isConfigured(resolvedProvider)
    }

    func cancelScoring() {
        scoringTask?.cancel()
        scoringTask = nil
        isScoringUnscoredJobs = false
        scoringProgress = "Scoring cancelled. Scored \(scoredCount) of \(totalToScore) jobs."
    }

    func loadProfile() async {
        let store = ProfileStore(database: AppDatabase.shared)
        if let profile = try? await store.fetch() {
            minMatchScore = profile.minMatchScore
        }
    }

    func saveMinScore() async {
        let store = ProfileStore(database: AppDatabase.shared)
        do { try await store.setMinimumScore(minMatchScore) }
        catch {
            scoringProgress = "Couldn’t save the score threshold."
            await loadProfile()
        }
    }

    func scoreUnscoredJobs() async {
        guard !isScoringUnscoredJobs else { return }
        guard !RestoreCoordinator.shared.isRestoring else {
            scoringProgress = "A restore is in progress."
            return
        }

        // Ask the router for the right (client, model) for scoring (fast tier).
        let resolved = AIProviderRouter.shared.resolve(feature: .scoring)
        guard hasKeyForResolved, let client = AIClientFactory.make(resolved.provider) else {
            scoringProgress = "Set up the selected provider in Settings → AI."
            return
        }

        isScoringUnscoredJobs = true
        scoringProgress = "Loading unscored jobs..."
        scoredCount = 0

        let db = AppDatabase.shared
        let appStore = ApplicationStore(database: db)
        let profileStore = ProfileStore(database: db)

        guard let profile = try? await profileStore.fetch() else {
            scoringProgress = "No profile found. Complete onboarding first."
            isScoringUnscoredJobs = false
            return
        }

        // Get unscored jobs
        let unscored: [Application]
        do {
            unscored = try await appStore.fetchAll(status: .discovered, limit: 50, includeSample: false, forScoring: true)
        } catch {
            scoringProgress = "Couldn’t read your jobs. Try again."
            isScoringUnscoredJobs = false
            return
        }
        totalToScore = unscored.count

        if unscored.isEmpty {
            scoringProgress = "No eligible jobs in your inbox. Examples and Himalayas listings are excluded."
            isScoringUnscoredJobs = false
            return
        }

        let scorer = JobScorer(aiClient: client, modelID: resolved.model.id)

        scoringProgress = "Scoring \(unscored.count) jobs with \(resolvedProvider.displayName)..."

        for app in unscored {
            guard !Task.isCancelled else { break }
            guard !RestoreCoordinator.shared.isRestoring else {
                scoringProgress = "Stopped for restore. Scored \(scoredCount) of \(totalToScore) jobs."
                isScoringUnscoredJobs = false
                return
            }
            let job = DiscoveredJob(
                id: app.id,
                title: app.title,
                company: app.company,
                location: app.location,
                url: app.url,
                applyUrl: app.applyUrl,
                platform: app.platform,
                description: app.description,
                department: app.department,
                metadata: [:]
            )

            if let result = try? await scorer.score(job: job, profile: profile) {
                do {
                    if try await appStore.saveScoreIfDiscovered(id: app.id, result: result, minimum: profile.minMatchScore) {
                        scoredCount += 1
                        scoringProgress = "Scored \(scoredCount)/\(totalToScore) jobs..."
                    }
                } catch {
                    scoringProgress = "Saved \(scoredCount)/\(totalToScore); one job could not be updated."
                }
            }
        }

        if !Task.isCancelled {
            scoringProgress = scoredCount == totalToScore
                ? "Scored all \(totalToScore) jobs."
                : "Scored \(scoredCount) of \(totalToScore). Check the provider and retry remaining jobs."
        }
        isScoringUnscoredJobs = false
    }
}

struct ScoringConfigView: View {
    private var viewModel: ScoringConfigViewModel { ScoringConfigViewModel.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Job Scoring")
                        .font(.landitPageTitle)
                        .foregroundStyle(Color.landitTextPrimary)

                    Text("Discovery pulls jobs from your sources without scoring them. Run this manually to have AI rank unscored jobs against your profile — reasoning, skill overlap, red flags, and a match score.")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Active scoring provider (read-only — set in Settings)
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    Text("Scoring Provider")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("This provider receives job details, profile preferences, skills and up to 4,000 characters of résumé text. Change it in Settings → AI.")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)

                    HStack(spacing: LanditSpacing.sm) {
                        Circle()
                            .fill(viewModel.hasKeyForResolved ? Color.landitGreen : Color.landitRed)
                            .frame(width: 8, height: 8)
                        Text(viewModel.resolvedProvider.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.landitTextPrimary)
                        Text("·")
                            .foregroundStyle(Color.landitTextTertiary)
                        Text(viewModel.resolvedModelName)
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)
                        Spacer()
                        if !viewModel.hasKeyForResolved {
                            Text("Setup needed")
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitRed)
                        }
                    }
                    .padding(LanditSpacing.md)
                    .background(Color.landitCard)
                    .cornerRadius(LanditRadius.md)
                    .overlay(
                        RoundedRectangle(cornerRadius: LanditRadius.md)
                            .stroke(Color.landitBorder, lineWidth: 1)
                    )
                }
                .landitCard()

                // Score threshold
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    Text("Minimum Match Score")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Jobs scoring below this threshold won't be recommended for applying.")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)

                    HStack(spacing: LanditSpacing.lg) {
                        Slider(value: Binding(
                            get: { Double(viewModel.minMatchScore) },
                            set: { viewModel.minMatchScore = Int($0) }
                        ), in: 0...100, step: 5)

                        Text("\(viewModel.minMatchScore)")
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .foregroundStyle(scoreColor(viewModel.minMatchScore))
                            .frame(width: 50)
                    }

                    HStack(spacing: LanditSpacing.xl) {
                        scoreLabel(range: "90-100", label: "Perfect", color: .landitGreen)
                        scoreLabel(range: "70-89", label: "Strong", color: .landitBlue)
                        scoreLabel(range: "50-69", label: "Partial", color: .landitYellow)
                        scoreLabel(range: "0-49", label: "Poor", color: .landitRed)
                    }

                    Button("Save Threshold") {
                        Task { await viewModel.saveMinScore() }
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                }
                .landitCard()

                // Score unscored jobs
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    Text("Score Discovered Jobs")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Score up to 50 inbox jobs at a time. Examples and Himalayas listings are excluded.")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)

                    HStack(spacing: LanditSpacing.md) {
                        Button {
                            viewModel.scoringTask = Task { await viewModel.scoreUnscoredJobs() }
                        } label: {
                            HStack(spacing: LanditSpacing.sm) {
                                if viewModel.isScoringUnscoredJobs {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "star.fill")
                                }
                                Text(viewModel.isScoringUnscoredJobs ? "Scoring…" : "Score inbox jobs")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundStyle(Color.actionInk)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, LanditSpacing.md)
                            .background(viewModel.isScoringUnscoredJobs || !viewModel.hasKeyForResolved ? Color.landitTextSecondary : Color.landitPurple)
                            .cornerRadius(LanditRadius.md)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!viewModel.hasKeyForResolved || viewModel.isScoringUnscoredJobs || RestoreCoordinator.shared.isRestoring)

                        HStack {
                            AIModelPicker(feature: .scoring).disabled(viewModel.isScoringUnscoredJobs)
                            Spacer()
                        }

                        if viewModel.isScoringUnscoredJobs {
                            Button {
                                viewModel.cancelScoring()
                            } label: {
                                Text("Cancel")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.landitRed)
                                    .padding(.vertical, LanditSpacing.md)
                                    .padding(.horizontal, LanditSpacing.lg)
                                    .background(Color.landitRed.opacity(0.1))
                                    .cornerRadius(LanditRadius.md)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !viewModel.scoringProgress.isEmpty {
                        Text(viewModel.scoringProgress)
                            .font(.landitSmall)
                            .foregroundStyle(Color.landitTextSecondary)
                    }

                    if viewModel.totalToScore > 0 {
                        ProgressView(value: Double(viewModel.scoredCount), total: Double(max(viewModel.totalToScore, 1)))
                            .tint(Color.landitPurple)
                    }
                }
                .landitCard()

                // How scoring works
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    Text("How Scoring Works")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)

                    VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                        bulletPoint("Your resume and profile are compared against each job posting")
                        bulletPoint("AI evaluates role match, skill overlap, location fit, and red flags")
                        bulletPoint("Each job gets a 0-100 score with detailed reasoning")
                        bulletPoint("A tailored cover letter is auto-generated for strong matches")
                        bulletPoint("Jobs are moved from 'Discovered' to 'Matched' after scoring")
                    }
                }
                .landitCard()
            }
            .padding(LanditSpacing.xl)
        }
        .task {
            await viewModel.loadProfile()
        }
    }

    private func scoreColor(_ score: Int) -> Color {
        switch score {
        case 90...100: return .landitGreen
        case 70..<90: return .landitBlue
        case 50..<70: return .landitYellow
        default: return .landitRed
        }
    }

    private func scoreLabel(range: String, label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(range): \(label)")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextSecondary)
        }
    }

    private func bulletPoint(_ text: String) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.sm) {
            Text("•")
                .foregroundStyle(Color.landitPurple)
            Text(text)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextSecondary)
        }
    }
}
