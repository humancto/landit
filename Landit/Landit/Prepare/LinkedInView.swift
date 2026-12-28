import SwiftUI

@MainActor @Observable
final class LinkedInViewModel {
    static let shared = LinkedInViewModel()

    var profileText: String = ""
    var linkedinUrl: String = ""
    var analysisResult: LinkedInAnalysisResult?
    var isAnalyzing = false
    var error: String?
    var targetRoles: String = ""
    var skills: String = ""
    var analysisHistory: [AnalysisRecord] = []
    var previousScore: Int?

    private let analysisStore = AnalysisStore()

    func load() async {
        let store = ProfileStore(database: AppDatabase.shared)
        if let profile = try? await store.fetch() {
            linkedinUrl = profile.linkedinUrl
            targetRoles = profile.targetRoles.value.joined(separator: ", ")
            skills = profile.skillsPrimary.value.joined(separator: ", ")
        }
    }

    func analyze() async {
        guard !profileText.isEmpty else { return }
        isAnalyzing = true
        error = nil
        defer { isAnalyzing = false }

        // LinkedIn profile parsing is fast/structural → fast tier via the router.
        guard let resolved = AIClientFactory.client(for: .profileAnalysis) else {
            error = "Choose a local model or cloud provider in Settings → AI."
            return
        }

        let analyzer = LinkedInAnalyzer(aiClient: resolved.client, modelID: resolved.modelID)
        do {
            let result = try await analyzer.analyze(
                profileText: profileText,
                targetRoles: targetRoles,
                skills: skills
            )
            analysisResult = result

            // Persist to DB
            try? await analysisStore.save(
                type: "linkedin",
                documentId: linkedinUrl.isEmpty ? "default" : linkedinUrl,
                result: result,
                score: result.score,
                aiModel: resolved.modelID
            )
            await loadHistory()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadCached() async {
        let docId = linkedinUrl.isEmpty ? "default" : linkedinUrl
        if let cached = await analysisStore.fetchLatest(type: "linkedin", documentId: docId, as: LinkedInAnalysisResult.self) {
            analysisResult = cached.result
        }
        await loadHistory()
    }

    private func loadHistory() async {
        let docId = linkedinUrl.isEmpty ? "default" : linkedinUrl
        analysisHistory = await analysisStore.fetchHistory(type: "linkedin", documentId: docId)
        if let pair = await analysisStore.fetchLastTwo(type: "linkedin", documentId: docId),
           let prev = pair.previous {
            previousScore = prev.score
        } else {
            previousScore = nil
        }
    }

    func openLinkedIn() {
        guard !linkedinUrl.isEmpty, let url = URL(string: linkedinUrl) else { return }
        NSWorkspace.shared.open(url)
    }
}

struct LinkedInView: View {
    private var viewModel: LinkedInViewModel { LinkedInViewModel.shared }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("LinkedIn Profile")
                        .font(.landitPageTitle)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Paste your profile to get AI-powered scoring and suggestions")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()
                if !viewModel.linkedinUrl.isEmpty {
                    Button {
                        viewModel.openLinkedIn()
                    } label: {
                        Label("Open LinkedIn", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(LanditSecondaryButtonStyle())
                }
            }
            .padding(LanditSpacing.lg)

            Divider().background(Color.landitBorder)

            if viewModel.isAnalyzing {
                AIAnalyzingView(analysisType: "LinkedIn profile")
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                    // Instructions
                    HStack(spacing: LanditSpacing.md) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Color.landitBlue)
                        Text("Open your LinkedIn profile in a browser, select all (Cmd+A), copy (Cmd+C), and paste below. This gives the AI the full context to score your profile.")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                    .padding(LanditSpacing.md)
                    .background(Color.landitBlue.opacity(0.05))
                    .cornerRadius(LanditRadius.md)

                    // Paste area
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        Text("Profile Content")
                            .font(.landitSmall)
                            .foregroundStyle(Color.landitTextSecondary)
                        ZStack(alignment: .topLeading) {
                            if viewModel.profileText.isEmpty {
                                Text("Paste your LinkedIn profile content here...")
                                    .font(.landitBody)
                                    .foregroundStyle(Color.landitTextTertiary)
                                    .padding(LanditSpacing.sm)
                                    .padding(.top, 2)
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: Binding(get: { viewModel.profileText }, set: { viewModel.profileText = $0 }))
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextPrimary)
                                .scrollContentBackground(.hidden)
                                .padding(LanditSpacing.sm)
                        }
                        .background(Color.landitInput)
                        .cornerRadius(LanditRadius.md)
                        .frame(height: 200)
                    }

                    // Analyze button
                    HStack {
                        Button {
                            Task { await viewModel.analyze() }
                        } label: {
                            HStack(spacing: LanditSpacing.xs) {
                                Image(systemName: "sparkles")
                                Text(viewModel.analysisResult == nil ? "Analyze Profile" : "Re-analyze")
                            }
                        }
                        .buttonStyle(LanditPrimaryButtonStyle())
                        .disabled(viewModel.profileText.isEmpty)

                        AIModelPicker(feature: .profileAnalysis)

                        if let error = viewModel.error {
                            Text(error)
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitRed)
                        }
                    }

                    // Results
                    if let result = viewModel.analysisResult {
                        Divider().background(Color.landitBorder)

                        // Overall score
                        HStack(spacing: LanditSpacing.lg) {
                            VStack(spacing: LanditSpacing.xs) {
                                Text("\(result.score)")
                                    .font(.system(size: 48, weight: .bold, design: .rounded))
                                    .foregroundStyle(scoreColor(result.score))
                                Text("Overall Score")
                                    .font(.landitCaption)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            .frame(width: 120)
                            .padding(LanditSpacing.lg)
                            .landitCard()

                            VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                                Text(result.profileCompleteness)
                                    .font(.landitBody)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(LanditSpacing.lg)
                            .landitCard()
                        }

                        // Section scores
                        HStack(spacing: LanditSpacing.lg) {
                            sectionScoreCard("Headline", score: result.headlineScore)
                            sectionScoreCard("About", score: result.aboutScore)
                            sectionScoreCard("Experience", score: result.experienceScore)
                            sectionScoreCard("Skills", score: result.skillsScore)
                        }

                        // Headline suggestion
                        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                            Text("Headline Suggestion")
                                .font(.landitSectionHeader)
                                .foregroundStyle(Color.landitTextPrimary)
                            Text(result.headlineSuggestion)
                                .font(.landitBody)
                                .foregroundStyle(Color.landitGreen)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(LanditSpacing.lg)
                        .landitCard()

                        // About section
                        HStack(alignment: .top, spacing: LanditSpacing.lg) {
                            listSection("About — Strengths", items: result.aboutStrengths, icon: "checkmark.circle.fill", color: .landitGreen)
                            listSection("About — Improvements", items: result.aboutSuggestions, icon: "lightbulb.fill", color: .landitBlue)
                        }

                        // Experience + Skills suggestions
                        HStack(alignment: .top, spacing: LanditSpacing.lg) {
                            listSection("Experience Tips", items: result.experienceSuggestions, icon: "briefcase.fill", color: .landitPurple)
                            listSection("Skills to Add", items: result.skillsSuggestions, icon: "plus.circle.fill", color: .landitBlue)
                        }

                        // Top suggestions
                        listSection("Top Priorities", items: result.overallSuggestions, icon: "star.fill", color: .landitYellow)
                    }
                }
                .padding(LanditSpacing.xl)
            }
            } // else (not analyzing)
        }
        .background(Color.landitBg)
        .task {
            await viewModel.load()
            await viewModel.loadCached()
        }
    }

    private func sectionScoreCard(_ title: String, score: Int) -> some View {
        VStack(spacing: LanditSpacing.xs) {
            Text("\(score)")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(scoreColor(score))
            Text(title)
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(LanditSpacing.md)
        .landitCard()
    }

    private func listSection(_ title: String, items: [String], icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            Text(title)
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: LanditSpacing.sm) {
                    Image(systemName: icon)
                        .font(.system(size: 12))
                        .foregroundStyle(color)
                        .frame(width: 16)
                    Text(item)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LanditSpacing.lg)
        .landitCard()
    }

    private func scoreColor(_ score: Int) -> Color {
        if score >= 80 { return Color.landitGreen }
        if score >= 60 { return Color.landitYellow }
        return Color.landitRed
    }
}
