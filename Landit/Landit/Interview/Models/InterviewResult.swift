import Foundation
import GRDB

struct InterviewSession: Codable, Identifiable, Sendable {
    var id: String
    var date: String
    var durationSeconds: Int
    var interviewType: String
    var difficulty: String
    var language: String
    var overallScore: Int
    var categoryScores: String  // JSON
    var strengths: String       // JSON array
    var weaknesses: String      // JSON array
    var suggestedAnswers: String // JSON
    var summary: String
    var transcript: String      // JSON
    var recordingPath: String?
    var jobDescription: String
    var resumeContext: String
    var templateId: String?
    var applicationId: String?
    var aiProvider: String
    var aiModel: String
    var mode: String?
    var updatedAt: String?
}

extension InterviewSession: FetchableRecord, PersistableRecord {
    static let databaseTableName = "interviewSessions"
}

struct CategoryScore: Codable, Sendable {
    let category: String
    let score: Int
    let feedback: String
}

struct SuggestedAnswer: Codable, Sendable {
    let question: String
    let userAnswer: String
    let betterAnswer: String
}

struct TranscriptEntry: Codable, Sendable {
    let role: String  // "user" or "model"
    let text: String
    let timestamp: Double
}
