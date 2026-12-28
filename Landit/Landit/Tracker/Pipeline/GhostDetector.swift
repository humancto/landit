import Foundation
import GRDB

actor GhostDetector {
    private let store: ApplicationStore

    init(store: ApplicationStore) {
        self.store = store
    }

    func detectGhosts(thresholdDays: Int = 14, now: Date = Date(), includeSample: Bool = true) async throws -> [Application] {
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -thresholdDays, to: now)!
        let cutoffString = CachedFormatters.iso8601.string(from: cutoff)

        return try await store.database.dbWriter.read { db in
            var query = Application
                .filter(Column("status") == ApplicationStatus.applied.rawValue)
                .filter(Column("appliedAt") != nil)
                .filter(Column("appliedAt") <= cutoffString)
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.order(Column("appliedAt").asc).fetchAll(db)
        }
    }
}
