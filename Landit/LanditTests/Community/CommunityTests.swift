import Foundation
import Testing
@testable import Landit

@Test func signalBenchmarkCalculates() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = SignalStore(database: db)

    for i in 1...10 {
        let signal = AnonymousSignal(
            id: "sig-\(i)", timestamp: ISO8601DateFormatter().string(from: Date()),
            company: i <= 5 ? "Google" : "Meta", role: "SWE",
            interviewType: "technical", difficulty: "senior",
            overallScore: 70 + i, categoryScores: "[]",
            durationSeconds: 1200 + i * 60, resumeMatchScore: 80, missingSkillCount: 2
        )
        try await store.save(signal)
    }

    let benchmark = SignalBenchmark(store: store)

    // All signals
    let all = try await benchmark.calculate()
    #expect(all != nil)
    #expect(all!.count == 10)
    #expect(all!.avgScore > 70)

    // Filtered by company
    let google = try await benchmark.calculate(company: "Google")
    #expect(google != nil)
    #expect(google!.count == 5)
}

@Test func signalBenchmarkReturnsNilForNoData() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = SignalStore(database: db)
    let benchmark = SignalBenchmark(store: store)

    let result = try await benchmark.calculate()
    #expect(result == nil)
}

@Test func completedInterviewFeedsLocalPersonalBenchmark() async throws {
    let db = try AppDatabase.makeEmpty()
    let sessionStore = SessionStore(database: db)
    let session = InterviewSession(
        id: "benchmark-session",
        date: ISO8601DateFormatter().string(from: Date()),
        durationSeconds: 900,
        interviewType: "technical",
        difficulty: "senior",
        language: "English",
        overallScore: 88,
        categoryScores: "[{\"category\":\"Communication\",\"score\":90,\"feedback\":\"Clear\"}]",
        strengths: "[]",
        weaknesses: "[]",
        suggestedAnswers: "[]",
        summary: "Strong session",
        transcript: "[]",
        jobDescription: "",
        resumeContext: "",
        aiProvider: "test",
        aiModel: "test"
    )

    try await sessionStore.save(session)

    let signalStore = SignalStore(database: db)
    #expect(try await signalStore.count() == 1)
    let benchmark = try await SignalBenchmark(store: signalStore).calculate(company: "Personal", role: "technical")
    #expect(benchmark?.count == 1)
    #expect(benchmark?.avgScore == 88)
    #expect(benchmark?.categoryAvgs["Communication"] == 90)
}

@Test func salaryRoleMatchingPrefersSpecificCodes() async {
    let service = SalaryDataService()
    let matches = await service.matchRoles(["Machine Learning Engineer", "Software Engineer"])

    #expect(matches.count == 2)
    #expect(matches[0].socCode == "15-2051")
    #expect(matches[1].socCode == "15-1252")
}

@Test func salaryLocationMappingHandlesCitiesStatesAndRemote() {
    #expect(SalaryDataService.stateFIPS(for: "San Francisco, CA") == "06")
    #expect(SalaryDataService.stateFIPS(for: "California") == "06")
    #expect(SalaryDataService.stateFIPS(for: "remote") == nil)
    #expect(SalaryDataService.stateFIPS(for: "Atlantis") == nil)
}

@Test func salaryCacheRoundTripReplacesStaleTargetRoles() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = SalaryCacheStore(database: db)
    let insight = SalaryInsight(
        role: "Software Engineer",
        blsLabel: "Software Developers",
        bls: BLSSalaryData(mean: 170_000, p25: 140_000, median: 165_000, p75: 195_000, p90: 220_000, year: "2025"),
        h1b: nil
    )

    try await store.save([SalaryCacheEntry.from(insight: insight)])
    let first = try await store.fetchAll()
    #expect(first.count == 1)
    #expect(first.first?.toInsight.bls?.median == 165_000)

    let replacement = SalaryInsight(
        role: "Product Manager",
        blsLabel: "Management Analysts",
        bls: BLSSalaryData(mean: 150_000, p25: 120_000, median: 145_000, p75: 175_000, p90: 200_000, year: "2025"),
        h1b: nil
    )
    try await store.save([SalaryCacheEntry.from(insight: replacement)])
    let second = try await store.fetchAll()
    #expect(second.count == 1)
    #expect(second.first?.role == "Product Manager")
    #expect(try await store.lastFetchDate() != nil)
}
