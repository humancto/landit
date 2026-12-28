import Foundation

struct BenchmarkResult: Sendable {
    var count: Int
    var avgScore: Double
    var topScore: Int
    var avgDuration: Int
    var categoryAvgs: [String: Double]
}

actor SignalBenchmark {
    private let store: SignalStore

    init(store: SignalStore) {
        self.store = store
    }

    func calculate(company: String? = nil, role: String? = nil) async throws -> BenchmarkResult? {
        let all = try await store.fetchAll()

        var filtered = all
        if let company, !company.isEmpty {
            filtered = filtered.filter { $0.company.localizedCaseInsensitiveContains(company) }
        }
        if let role, !role.isEmpty {
            filtered = filtered.filter { $0.role.localizedCaseInsensitiveContains(role) }
        }

        guard !filtered.isEmpty else { return nil }

        let scores = filtered.map(\.overallScore)
        let avgScore = Double(scores.reduce(0, +)) / Double(scores.count)
        let topScore = scores.max() ?? 0
        let avgDuration = filtered.reduce(0) { $0 + $1.durationSeconds } / filtered.count

        // Category averages
        var categoryTotals: [String: (total: Int, count: Int)] = [:]
        for signal in filtered {
            if let data = signal.categoryScores.data(using: .utf8),
               let cats = try? JSONDecoder().decode([CategoryScore].self, from: data) {
                for cat in cats {
                    let existing = categoryTotals[cat.category] ?? (0, 0)
                    categoryTotals[cat.category] = (existing.total + cat.score, existing.count + 1)
                }
            }
        }
        let categoryAvgs = categoryTotals.mapValues { Double($0.total) / Double($0.count) }

        return BenchmarkResult(
            count: filtered.count,
            avgScore: avgScore,
            topScore: topScore,
            avgDuration: avgDuration,
            categoryAvgs: categoryAvgs
        )
    }
}
