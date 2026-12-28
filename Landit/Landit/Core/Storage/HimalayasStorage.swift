import Foundation
import GRDB

extension ApplicationStore {
    /// Only an untouched, unlinked discovery is disposable. For a personal
    /// tracking record, keep the user's status, notes and every relationship.
    /// Remove the listing itself and both outgoing links in the same write.
    func retireHimalayas(closedID: String? = nil, now: Date = Date()) async throws {
        try await database.dbWriter.write { db in
            let ids = try String.fetchAll(db, sql: """
                SELECT id FROM applications
                WHERE platform = 'himalayas' AND isSample = 0 AND url IS NOT NULL
                AND (id = ? OR CASE WHEN json_valid(metadata) THEN
                    COALESCE(CAST(json_extract(metadata, '$.expires') AS REAL), 0) <= ?
                    ELSE 1 END)
                """, arguments: [closedID, now.timeIntervalSince1970])
            for id in ids {
                try db.execute(sql: """
                    DELETE FROM applications
                    WHERE id = ? AND status = 'discovered' AND source = 'Himalayas'
                    AND lastActivity IS NULL AND appliedAt IS NULL AND followUpDate IS NULL
                    AND followUpCount = 0 AND notes = '' AND tags = '' AND tailoredResume = ''
                    AND matchScore IS NULL AND coverLetter IS NULL AND reasoning IS NULL
                    AND NOT EXISTS (SELECT 1 FROM interviewSessions WHERE applicationId = applications.id)
                    AND NOT EXISTS (SELECT 1 FROM videoRecordings WHERE applicationId = applications.id)
                    AND NOT EXISTS (SELECT 1 FROM offers WHERE applicationId = applications.id)
                    AND NOT EXISTS (SELECT 1 FROM documents WHERE applicationId = applications.id)
                    AND NOT EXISTS (SELECT 1 FROM prepNotes WHERE applicationId = applications.id)
                    AND NOT EXISTS (SELECT 1 FROM followUpAttempts WHERE applicationId = applications.id)
                    AND NOT EXISTS (SELECT 1 FROM applicationPackets WHERE applicationId = applications.id)
                    AND NOT EXISTS (SELECT 1 FROM applicationExecutionAttempts WHERE applicationId = applications.id)
                    AND NOT EXISTS (SELECT 1 FROM applicationFieldAudit WHERE applicationId = applications.id)
                    """, arguments: [id])
                if db.changesCount == 0 {
                    try db.execute(sql: """
                        UPDATE applications SET url = NULL, applyUrl = NULL, location = NULL,
                            description = '', salaryMin = NULL, salaryMax = NULL, metadata = '{}'
                        WHERE id = ? AND platform = 'himalayas'
                        """, arguments: [id])
                }
            }
        }
    }
}
