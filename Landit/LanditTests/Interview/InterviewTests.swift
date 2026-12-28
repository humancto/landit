import Foundation
import Testing
@testable import Landit

// MARK: - Interview Session Store Tests

@Test func sessionStoreRoundTrip() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = SessionStore(database: db)

    let session = InterviewSession(
        id: "sess-1",
        date: ISO8601DateFormatter().string(from: Date()),
        durationSeconds: 1200,
        interviewType: "technical",
        difficulty: "senior",
        language: "English",
        overallScore: 82,
        categoryScores: "[]",
        strengths: "[\"Good communication\"]",
        weaknesses: "[\"Needs more depth\"]",
        suggestedAnswers: "[]",
        summary: "Strong technical interview",
        transcript: "[]",
        jobDescription: "SWE at Google",
        resumeContext: "Test resume",
        aiProvider: "gemini",
        aiModel: "gemini-2.0-flash"
    )

    try await store.save(session)
    let fetched = try await store.fetch(id: "sess-1")
    #expect(fetched?.overallScore == 82)
    #expect(fetched?.interviewType == "technical")
}

@Test func sessionStoreCountAndAverage() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = SessionStore(database: db)

    for i in 1...3 {
        let session = InterviewSession(
            id: "avg-\(i)", date: ISO8601DateFormatter().string(from: Date()),
            durationSeconds: 600, interviewType: "behavioral", difficulty: "mid",
            language: "English", overallScore: 60 + i * 10,
            categoryScores: "[]", strengths: "[]", weaknesses: "[]",
            suggestedAnswers: "[]", summary: "Test", transcript: "[]",
            jobDescription: "", resumeContext: "",
            aiProvider: "gemini", aiModel: "gemini-2.0-flash"
        )
        try await store.save(session)
    }

    let count = try await store.count()
    #expect(count == 3)

    let avg = try await store.averageScore()
    #expect(avg != nil)
    #expect(avg! >= 79 && avg! <= 81) // (70+80+90)/3 = 80
}

@Test func sessionStoreFetchByType() async throws {
    let db = try AppDatabase.makeEmpty()
    let store = SessionStore(database: db)

    let tech = InterviewSession(
        id: "type-1", date: ISO8601DateFormatter().string(from: Date()),
        durationSeconds: 600, interviewType: "technical", difficulty: "mid",
        language: "English", overallScore: 75, categoryScores: "[]",
        strengths: "[]", weaknesses: "[]", suggestedAnswers: "[]",
        summary: "Test", transcript: "[]", jobDescription: "", resumeContext: "",
        aiProvider: "gemini", aiModel: "gemini-2.0-flash"
    )
    let behavioral = InterviewSession(
        id: "type-2", date: ISO8601DateFormatter().string(from: Date()),
        durationSeconds: 600, interviewType: "behavioral", difficulty: "mid",
        language: "English", overallScore: 85, categoryScores: "[]",
        strengths: "[]", weaknesses: "[]", suggestedAnswers: "[]",
        summary: "Test", transcript: "[]", jobDescription: "", resumeContext: "",
        aiProvider: "gemini", aiModel: "gemini-2.0-flash"
    )

    try await store.save(tech)
    try await store.save(behavioral)

    let techResults = try await store.fetchByType(.technical)
    #expect(techResults.count == 1)
    #expect(techResults.first?.id == "type-1")
}

// MARK: - ProctorAlert Tests

@Test func proctorAlertMessages() {
    let alerts: [ProctorAlert] = [
        .multipleFaces(count: 2),
        .noFaceDetected,
        .darkCamera,
        .staticFrame,
        .lookingAway,
    ]
    for alert in alerts {
        #expect(!alert.message.isEmpty)
    }
}

@Test func proctorAlertSeverity() {
    #expect(ProctorAlert.multipleFaces(count: 2).severity == .high)
    #expect(ProctorAlert.noFaceDetected.severity == .medium)
    #expect(ProctorAlert.darkCamera.severity == .high)
    #expect(ProctorAlert.lookingAway.severity == .low)
}

// MARK: - Category Score Tests

@Test func categoryScoreCodable() throws {
    let score = CategoryScore(category: "Technical", score: 85, feedback: "Great depth")
    let data = try JSONEncoder().encode(score)
    let decoded = try JSONDecoder().decode(CategoryScore.self, from: data)
    #expect(decoded.category == "Technical")
    #expect(decoded.score == 85)
}

@Test func transcriptEntryCodable() throws {
    let entry = TranscriptEntry(role: "user", text: "Hello", timestamp: 1.5)
    let data = try JSONEncoder().encode(entry)
    let decoded = try JSONDecoder().decode(TranscriptEntry.self, from: data)
    #expect(decoded.role == "user")
    #expect(decoded.timestamp == 1.5)
}
