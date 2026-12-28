import SwiftUI

@MainActor @Observable
final class BenchmarksViewModel {
    var benchmark: BenchmarkResult?
    var companyFilter: String = ""
    var roleFilter: String = ""
    var isLoading = false
    var signalCount: Int = 0

    private var benchmarkEngine: SignalBenchmark?
    private var signalStore: SignalStore?

    func setup(db: AppDatabase) {
        let store = SignalStore(database: db)
        self.signalStore = store
        self.benchmarkEngine = SignalBenchmark(store: store)
    }

    func load() async {
        guard let benchmarkEngine, let signalStore else { return }
        isLoading = true
        do {
            signalCount = try await signalStore.count()
        } catch {
            ToastManager.shared.show("Couldn't load signal count", style: .error)
        }
        do {
            benchmark = try await benchmarkEngine.calculate(
                company: companyFilter.isEmpty ? nil : companyFilter,
                role: roleFilter.isEmpty ? nil : roleFilter
            )
        } catch {
            ToastManager.shared.show("Couldn't load benchmark data", style: .error)
        }
        isLoading = false
    }
}

struct BenchmarksView: View {
    @State private var viewModel = BenchmarksViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                Text("Benchmarks")
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)

                Text("Personal benchmarks from your completed interview sessions. All data stays on device.")
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextSecondary)

                // Filters
                HStack(spacing: LanditSpacing.md) {
                    SearchBar(text: $viewModel.companyFilter, placeholder: "Filter by company...")
                        .frame(maxWidth: 250)
                    SearchBar(text: $viewModel.roleFilter, placeholder: "Filter by role...")
                        .frame(maxWidth: 250)
                    Button("Apply") {
                        Task { await viewModel.load() }
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                }

                if viewModel.isLoading {
                    MascotLoadingView(mascot: DragonMascot(size: 90), message: "Gathering benchmark data...")
                } else if let result = viewModel.benchmark {
                    benchmarkCards(result)
                    if !result.categoryAvgs.isEmpty {
                        categorySection(result)
                    }
                } else {
                        IllustratedEmptyState(
                            mascot: DragonMascot(size: 120),
                            title: "No Benchmark Data",
                            message: "Complete a mock interview to build your benchmarks (\(viewModel.signalCount) sessions so far).",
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
            viewModel.setup(db: AppDatabase.shared)
            await viewModel.load()
        }
        .onChange(of: viewModel.companyFilter) { _, _ in
            Task { await viewModel.load() }
        }
        .onChange(of: viewModel.roleFilter) { _, _ in
            Task { await viewModel.load() }
        }
    }

    private func benchmarkCards(_ result: BenchmarkResult) -> some View {
        HStack(spacing: LanditSpacing.lg) {
            StatCard(value: "\(result.count)", label: "Sessions", indicator: .landitBlue, icon: "number")
            StatCard(value: String(format: "%.0f", result.avgScore), label: "Avg Score", indicator: .landitGreen, icon: "star")
            StatCard(value: "\(result.topScore)", label: "Top Score", indicator: .landitPurple, icon: "trophy")
            StatCard(value: formatDuration(result.avgDuration), label: "Avg Duration", indicator: .landitOrange, icon: "clock")
        }
    }

    private func categorySection(_ result: BenchmarkResult) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("Category Averages")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)

            ForEach(result.categoryAvgs.sorted(by: { $0.key < $1.key }), id: \.key) { category, avg in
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

    private func formatDuration(_ seconds: Int) -> String {
        let mins = seconds / 60
        return "\(mins)m"
    }
}
