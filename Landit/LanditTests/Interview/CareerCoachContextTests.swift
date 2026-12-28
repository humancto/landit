import Foundation
import Testing
@testable import Landit

@Suite("Career Coach context excludes sample data")
struct CareerCoachContextTests {
    @Test func contextAndPromptExcludeSampleRows() async throws {
        let db = try await SampleFixture.seeded()
        var real = SampleFixture.realApplication()
        real.status = ApplicationStatus.applied.rawValue
        try await ApplicationStore(database: db).insert(real)
        try await SampleFixture.insert(db, """
            INSERT INTO interviewSessions (id, date, durationSeconds, interviewType, difficulty, overallScore,
                categoryScores, summary, aiProvider, aiModel)
            VALUES ('real-session', '2026-01-01T00:00:00Z', 600, 'technical', 'mid', 61, '[]', 'ok', 'x', 'y')
            """)

        let context = await CareerCoachContext.load(
            appStore: ApplicationStore(database: db),
            sessionStore: SessionStore(database: db)
        )
        #expect(context.totalJobs == 1)
        #expect(context.appliedCount == 1)
        #expect(context.interviewingCount == 0)
        #expect(context.offersCount == 0)
        #expect(context.recentSessions == [.init(interviewType: "technical", overallScore: 61)])

        let prompt = CareerCoachViewModel.systemPrompt(userContext: context.promptSections.joined(separator: "\n\n"))
        #expect(prompt.contains("JOB PIPELINE: 1 total jobs, 1 applied, 0 interviewing, 0 offers"))
        #expect(prompt.contains("61/100"))
        #expect(!prompt.contains("78/100"))
        for marker in SampleData.allMarkerStrings {
            #expect(!prompt.contains(marker))
        }
    }

    @Test func sampleOnlyDatabaseGivesEmptyContext() async throws {
        let db = try await SampleFixture.seeded()
        let context = await CareerCoachContext.load(
            appStore: ApplicationStore(database: db),
            sessionStore: SessionStore(database: db)
        )
        #expect(context == CareerCoachContext())
        #expect(context.promptSections.isEmpty)
    }
}
