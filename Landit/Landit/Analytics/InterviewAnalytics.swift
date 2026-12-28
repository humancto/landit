import Foundation

actor InterviewAnalytics {
    private let sessionStore: SessionStore

    init(sessionStore: SessionStore) {
        self.sessionStore = sessionStore
    }

    struct AnalyticsSummary: Sendable {
        var totalSessions: Int
        var averageScore: Double
        var recentImprovement: Double // percentage change last 5 vs prior 5
        var scoresByType: [String: Double]
        var categoryAverages: [String: Double]
        var weakAreas: [String] // categories below 70 avg
        var sessionHistory: [SessionHistoryItem]
    }

    struct SessionHistoryItem: Sendable, Identifiable {
        var id: String
        var date: String
        var type: String
        var difficulty: String
        var score: Int
    }

    func computeSummary() async throws -> AnalyticsSummary {
        // Analytics describe the user's own performance: no sample rows (KIN-18).
        let sessions = try await sessionStore.fetchAll(limit: 200, includeSample: false)
        let totalSessions = sessions.count
        let averageScore = sessions.isEmpty ? 0 : Double(sessions.reduce(0) { $0 + $1.overallScore }) / Double(totalSessions)

        // Recent improvement
        let recent5 = Array(sessions.prefix(5))
        let prior5 = Array(sessions.dropFirst(5).prefix(5))
        let recentAvg = recent5.isEmpty ? 0 : Double(recent5.reduce(0) { $0 + $1.overallScore }) / Double(recent5.count)
        let priorAvg = prior5.isEmpty ? 0 : Double(prior5.reduce(0) { $0 + $1.overallScore }) / Double(prior5.count)
        let improvement = priorAvg > 0 ? ((recentAvg - priorAvg) / priorAvg) * 100 : 0

        // Scores by type
        var typeScores: [String: [Int]] = [:]
        for s in sessions {
            typeScores[s.interviewType, default: []].append(s.overallScore)
        }
        let scoresByType = typeScores.mapValues { scores in
            Double(scores.reduce(0, +)) / Double(scores.count)
        }

        // Category averages
        var categoryTotals: [String: (total: Int, count: Int)] = [:]
        for s in sessions {
            if let data = s.categoryScores.data(using: .utf8),
               let cats = try? JSONDecoder().decode([CategoryScore].self, from: data) {
                for cat in cats {
                    let existing = categoryTotals[cat.category] ?? (0, 0)
                    categoryTotals[cat.category] = (existing.total + cat.score, existing.count + 1)
                }
            }
        }
        let categoryAverages = categoryTotals.mapValues { Double($0.total) / Double($0.count) }
        let weakAreas = categoryAverages.filter { $0.value < 70 }.map { $0.key }

        let history = sessions.map { SessionHistoryItem(
            id: $0.id, date: $0.date, type: $0.interviewType,
            difficulty: $0.difficulty, score: $0.overallScore
        )}

        return AnalyticsSummary(
            totalSessions: totalSessions,
            averageScore: averageScore,
            recentImprovement: improvement,
            scoresByType: scoresByType,
            categoryAverages: categoryAverages,
            weakAreas: weakAreas,
            sessionHistory: history
        )
    }
}
