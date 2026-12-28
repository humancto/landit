import Foundation
import Testing
@testable import Landit

// MARK: - Interview Analytics Tests

@Test func analyticsComputesSummary() async throws {
    let db = try AppDatabase.makeEmpty()
    let sessionStore = SessionStore(database: db)

    // Add some sessions
    for i in 1...5 {
        let session = InterviewSession(
            id: "analytics-\(i)", date: ISO8601DateFormatter().string(from: Date()),
            durationSeconds: 600, interviewType: "technical", difficulty: "mid",
            language: "English", overallScore: 60 + i * 5,
            categoryScores: "[{\"category\":\"Technical\",\"score\":\(60+i*5),\"feedback\":\"ok\"}]",
            strengths: "[]", weaknesses: "[]", suggestedAnswers: "[]",
            summary: "Test", transcript: "[]", jobDescription: "", resumeContext: "",
            aiProvider: "gemini", aiModel: "gemini-2.0-flash"
        )
        try await sessionStore.save(session)
    }

    let analytics = InterviewAnalytics(sessionStore: sessionStore)
    let summary = try await analytics.computeSummary()
    #expect(summary.totalSessions == 5)
    #expect(summary.averageScore > 0)
    #expect(!summary.categoryAverages.isEmpty)
}

// MARK: - Interview Countdown Tests

@Test func countdownDaysUntil() {
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd"

    var item = InterviewCountdownItem(
        id: "cd-1", company: "Google", role: "SWE",
        interviewDate: formatter.string(from: tomorrow),
        notificationsEnabled: true
    )
    #expect(item.daysUntil == 1)

    let nextWeek = Calendar.current.date(byAdding: .day, value: 7, to: Date())!
    item.interviewDate = formatter.string(from: nextWeek)
    #expect(item.daysUntil == 7)
}

@Test func countdownStoreRoundTrip() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = CountdownStore(database: db)

    let item = InterviewCountdownItem(
        id: "cd-2", company: "Meta", role: "PM",
        interviewDate: "2026-12-01",
        notificationsEnabled: true
    )
    try await store.save(item)

    let all = try await store.fetchAll()
    #expect(all.count == 1)
    #expect(all.first?.company == "Meta")
}

