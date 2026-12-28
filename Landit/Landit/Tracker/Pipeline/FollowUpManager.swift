import Foundation
import GRDB

actor FollowUpManager {
    private let store: ApplicationStore

    init(store: ApplicationStore) {
        self.store = store
    }

    func scheduleFollowUp(applicationId: String, days: Int = 7) async throws {
        let calendar = Calendar.current
        let followUpDate = calendar.date(byAdding: .day, value: days, to: Date())!
        let dateString = CachedFormatters.iso8601.string(from: followUpDate)

        try await store.database.dbWriter.write { db in
            try db.execute(sql: """
                UPDATE applications SET followUpDate = ?, lastActivity = ? WHERE id = ?
                """, arguments: [dateString, CachedFormatters.iso8601.string(from: Date()), applicationId])
        }
    }

    func getOverdue(now: Date = Date(), includeSample: Bool = true) async throws -> [Application] {
        let nowString = CachedFormatters.iso8601.string(from: now)
        return try await store.database.dbWriter.read { db in
            var query = Application
                .filter(Column("followUpDate") != nil)
                .filter(Column("followUpDate") <= nowString)
                .filter(Column("status") == ApplicationStatus.applied.rawValue || Column("status") == ApplicationStatus.interviewing.rawValue)
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.order(Column("followUpDate").asc).fetchAll(db)
        }
    }

    func incrementFollowUp(applicationId: String) async throws {
        try await store.database.dbWriter.write { db in
            guard var app = try Application.fetchOne(db, key: applicationId) else { return }
            app.followUpCount += 1
            app.lastActivity = CachedFormatters.iso8601.string(from: Date())
            let nextDate = Calendar.current.date(byAdding: .day, value: 7, to: Date())!
            app.followUpDate = CachedFormatters.iso8601.string(from: nextDate)
            try app.update(db)
        }
    }

    func dismiss(applicationId: String) async throws {
        try await store.database.dbWriter.write { db in
            try db.execute(sql: "UPDATE applications SET followUpDate = NULL WHERE id = ?", arguments: [applicationId])
        }
    }
}
