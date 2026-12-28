import Foundation
import GRDB

enum TrackingError: LocalizedError {
    case missing, link, duplicate, changed, invalid

    var errorDescription: String? {
        switch self {
        case .missing: return "Enter the role and company."
        case .link: return "Use the public HTTPS link to the job, without a login or password."
        case .duplicate: return "That link is already in My jobs. Open the existing job to update it."
        case .changed: return "This job has changed. Close the editor and reopen it before saving."
        case .invalid: return "Check the stage and field lengths. Notes can be up to 8,000 characters."
        }
    }
}

struct ManualOpportunity: Sendable {
    var role = ""
    var company = ""
    var location = ""
    var link = ""
    var notes = ""
    var stage = ApplicationStatus.matched
    static let stages: [ApplicationStatus] = [.matched, .applied, .interviewing, .offer]

    func application(now: Date) throws -> Application {
        let title = role.trimmingCharacters(in: .whitespacesAndNewlines)
        let employer = company.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !employer.isEmpty else { throw TrackingError.missing }
        guard Self.stages.contains(stage), [title, employer, place].allSatisfy({ $0.count <= 250 }),
              notes.count <= 8000 else { throw TrackingError.invalid }
        if !text.isEmpty {
            guard text.count <= 2048, let url = URL(string: text, encodingInvalidCharacters: false),
                  url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil else { throw TrackingError.link }
        }
        var app = Application.new(id: "manual_" + UUID().uuidString, title: title, company: employer,
                                  platform: "manual", url: text.isEmpty ? nil : text,
                                  location: place.isEmpty ? nil : place)
        let stamp = CachedFormatters.iso8601.string(from: now)
        app.status = stage.rawValue
        app.source = "Manual"
        app.notes = notes
        app.discoveredAt = stamp
        app.lastActivity = stamp
        app.updatedAt = stamp
        if stage == .applied {
            app.appliedAt = stamp
            app.followUpDate = Calendar.current.date(byAdding: .day, value: 7, to: now).map(CachedFormatters.iso8601.string(from:))
        }
        return app
    }
}

extension ApplicationStore {
    func addManual(_ draft: ManualOpportunity, now: Date = Date()) async throws -> String {
        let app = try draft.application(now: now)
        try await database.dbWriter.write { db in
            if let link = app.url {
                let canonical = JobDeduplicator.normalizeURL(link)
                let rows = try Row.fetchCursor(db, sql: """
                    SELECT url, applyUrl FROM applications WHERE isSample = 0 AND (url IS NOT NULL OR applyUrl IS NOT NULL)
                    """)
                while let row = try rows.next() {
                    let links: [String?] = [row["url"], row["applyUrl"]]
                    if links.compactMap({ $0 }).contains(where: { JobDeduplicator.normalizeURL($0) == canonical }) {
                        throw TrackingError.duplicate
                    }
                }
            }
            try app.insert(db)
        }
        return app.id
    }

    /// Change only the two user-authored fields. A background score, expiry
    /// cleanup or status transition must never be undone by an old editor.
    func updateTracking(original: Application, notes: String, followUp: Date?) async throws {
        guard notes.count <= 8000 else { throw TrackingError.invalid }
        let next = followUp.map(CachedFormatters.iso8601.string(from:))
        try await database.dbWriter.write { db in
            guard let app = try Application.fetchOne(db, key: original.id),
                  app.status == original.status, app.notes == original.notes, app.followUpDate == original.followUpDate
            else { throw TrackingError.changed }
            let maySchedule = app.status == "applied" || app.status == "interviewing"
            try db.execute(sql: """
                UPDATE applications SET notes = ?, followUpDate = ?, updatedAt = ? WHERE id = ? AND isSample = 0
                """, arguments: [notes, maySchedule ? next : app.followUpDate,
                                  CachedFormatters.iso8601.string(from: Date()), app.id])
            guard db.changesCount == 1 else { throw TrackingError.changed }
        }
    }
}
