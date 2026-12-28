import SwiftUI
import Charts

@MainActor @Observable
final class AnalyticsViewModel {
    var summary: InterviewAnalytics.AnalyticsSummary?
    var isLoading = false

    private var analytics: InterviewAnalytics?

    func setup(sessionStore: SessionStore) {
        self.analytics = InterviewAnalytics(sessionStore: sessionStore)
    }

    func load() async {
        guard let analytics else { return }
        isLoading = true
        do {
            summary = try await analytics.computeSummary()
        } catch {
            ToastManager.shared.show("Couldn't load interview analytics", style: .error)
        }
        isLoading = false
    }
}

struct AnalyticsView: View {
    @State private var viewModel = AnalyticsViewModel()
    let sessionStore: SessionStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                Text("Analytics")
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)

                if viewModel.isLoading {
                    MascotLoadingView(mascot: RocketMascot(size: 90), message: "Crunching your interview stats...")
                } else if let summary = viewModel.summary {
                    summaryCards(summary)
                    if !summary.sessionHistory.isEmpty {
                        scoreChart(summary)
                    }
                    if !summary.categoryAverages.isEmpty {
                        categoryBreakdown(summary)
                    }
                    if !summary.weakAreas.isEmpty {
                        weakAreasSection(summary)
                    }
                } else {
                    IllustratedEmptyState(
                        mascot: RocketMascot(size: 120),
                        title: "No Data Yet",
                        message: "Complete a mock interview to see your score trends and weak areas.",
                        action: { AppState.shared.selectedSection = .practice },
                        actionLabel: "Start Practice"
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(LanditSpacing.xl)
        }
        .background(Color.landitBg)
        .task {
            viewModel.setup(sessionStore: sessionStore)
            await viewModel.load()
        }
    }

    // MARK: - Summary Cards

    private func summaryCards(_ summary: InterviewAnalytics.AnalyticsSummary) -> some View {
        HStack(spacing: LanditSpacing.lg) {
            StatCard(
                value: "\(summary.totalSessions)",
                label: "Total Sessions",
                indicator: .landitBlue,
                icon: "mic"
            )
            StatCard(
                value: String(format: "%.0f", summary.averageScore),
                label: "Avg Score",
                indicator: .landitGreen,
                icon: "star"
            )
            StatCard(
                value: String(format: "%+.1f%%", summary.recentImprovement),
                label: "Recent Change",
                indicator: summary.recentImprovement >= 0 ? .landitGreen : .landitRed,
                icon: "arrow.up.right"
            )
        }
    }

    // MARK: - Score Chart

    private func scoreChart(_ summary: InterviewAnalytics.AnalyticsSummary) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("Score Trend")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)

            Chart(summary.sessionHistory.reversed()) { item in
                LineMark(
                    x: .value("Session", item.date.prefix(10).description),
                    y: .value("Score", item.score)
                )
                .foregroundStyle(Color.landitGreen)
                PointMark(
                    x: .value("Session", item.date.prefix(10).description),
                    y: .value("Score", item.score)
                )
                .foregroundStyle(Color.landitGreen)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 25, 50, 75, 100]) {
                    AxisValueLabel()
                        .foregroundStyle(Color.landitTextTertiary)
                    AxisGridLine()
                        .foregroundStyle(Color.landitBorder)
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel()
                        .foregroundStyle(Color.landitTextTertiary)
                }
            }
            .frame(height: 200)
        }
        .landitCard()
    }

    // MARK: - Category Breakdown

    private func categoryBreakdown(_ summary: InterviewAnalytics.AnalyticsSummary) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("Category Breakdown")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)

            ForEach(summary.categoryAverages.sorted(by: { $0.key < $1.key }), id: \.key) { category, avg in
                HStack {
                    Text(category)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                        .frame(width: 140, alignment: .leading)
                    ProgressView(value: avg / 100.0)
                        .tint(avg >= 70 ? Color.landitGreen : Color.landitYellow)
                    Text(String(format: "%.0f", avg))
                        .font(.landitMono)
                        .foregroundStyle(Color.landitTextSecondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
        }
        .landitCard()
    }

    // MARK: - Weak Areas

    private func weakAreasSection(_ summary: InterviewAnalytics.AnalyticsSummary) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("Areas to Improve")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)

            ForEach(summary.weakAreas, id: \.self) { area in
                HStack(spacing: LanditSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.landitYellow)
                        .font(.system(size: 14))
                    Text(area)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                    Spacer()
                    Text(String(format: "%.0f", summary.categoryAverages[area] ?? 0))
                        .font(.landitMono)
                        .foregroundStyle(Color.landitYellow)
                }
            }
        }
        .landitCard()
    }
}
