import Foundation

struct ScoreResult: Codable, Sendable {
    let score: Int
    let apply: Bool
    let reasoning: String
    let titleMatch: String?
    let skillOverlap: [String]
    let missingSkills: [String]
    let redFlags: [String]
    let coverLetter: String
    let improveMatch: String

    enum CodingKeys: String, CodingKey {
        case score, apply, reasoning
        case titleMatch = "title_match"
        case skillOverlap = "skill_overlap"
        case missingSkills = "missing_skills"
        case redFlags = "red_flags"
        case coverLetter = "cover_letter"
        case improveMatch = "improve_match"
    }
}
