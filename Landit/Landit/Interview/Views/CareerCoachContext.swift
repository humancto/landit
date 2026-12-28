import Foundation

/// The pipeline and interview context the Career Coach sends to an AI
/// provider. It owns every store read for that prompt, and every read
/// excludes sample rows (KIN-18): fictional jobs and scores must never shape
/// advice about the user's real search. Enforced by
/// `AIContextSampleAuditTests`.
struct CareerCoachContext: Sendable, Equatable {
    var recentSessions: [Summary] = []
    var totalJobs = 0
    var appliedCount = 0
    var interviewingCount = 0
    var offersCount = 0

    struct Summary: Sendable, Equatable {
        let interviewType: String
        let overallScore: Int
    }

    static func load(appStore: ApplicationStore, sessionStore: SessionStore) async -> CareerCoachContext {
        var context = CareerCoachContext()
        let sessions = (try? await sessionStore.fetchAll(limit: 5, includeSample: false)) ?? []
        context.recentSessions = sessions.map { Summary(interviewType: $0.interviewType, overallScore: $0.overallScore) }
        context.totalJobs = (try? await appStore.count(includeSample: false)) ?? 0
        context.appliedCount = (try? await appStore.count(status: .applied, includeSample: false)) ?? 0
        context.interviewingCount = (try? await appStore.count(status: .interviewing, includeSample: false)) ?? 0
        context.offersCount = (try? await appStore.count(status: .offer, includeSample: false)) ?? 0
        return context
    }

    /// Prompt sections, in the order the coach has always used.
    var promptSections: [String] {
        var parts: [String] = []
        if !recentSessions.isEmpty {
            let sessionSummary = recentSessions.map { s in
                "\(s.interviewType) interview — score: \(s.overallScore)/100"
            }.joined(separator: "\n")
            parts.append("RECENT INTERVIEW SESSIONS:\n" + sessionSummary)
        }
        if totalJobs > 0 {
            parts.append("JOB PIPELINE: \(totalJobs) total jobs, \(appliedCount) applied, \(interviewingCount) interviewing, \(offersCount) offers")
        }
        return parts
    }
}
