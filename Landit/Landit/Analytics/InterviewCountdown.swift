import Foundation
import GRDB

struct InterviewCountdownItem: Codable, Identifiable, Sendable {
    var id: String
    var company: String
    var role: String
    var interviewDate: String  // YYYY-MM-DD
    var notificationsEnabled: Bool
    var createdAt: String?
    var updatedAt: String?

    var daysUntil: Int {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: interviewDate) else { return 0 }
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: date).day ?? 0
    }
}

extension InterviewCountdownItem: FetchableRecord, PersistableRecord {
    static let databaseTableName = "interviewCountdowns"
}

actor CountdownStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func save(_ item: InterviewCountdownItem) async throws {
        var mutable = item
        mutable.updatedAt = CachedFormatters.iso8601.string(from: Date())
        let i = mutable
        try await database.dbWriter.write { db in
            try i.save(db)
        }
    }

    func fetchAll() async throws -> [InterviewCountdownItem] {
        try await database.dbWriter.read { db in
            try InterviewCountdownItem
                .order(Column("interviewDate").asc)
                .fetchAll(db)
        }
    }

    func fetchUpcoming() async throws -> [InterviewCountdownItem] {
        let today = DateFormatter.yyyyMMdd.string(from: Date())
        return try await database.dbWriter.read { db in
            try InterviewCountdownItem
                .filter(Column("interviewDate") >= today)
                .order(Column("interviewDate").asc)
                .fetchAll(db)
        }
    }

    func delete(id: String) async throws {
        _ = try await database.dbWriter.write { db in
            try InterviewCountdownItem.deleteOne(db, key: id)
        }
    }

}

private extension DateFormatter {
    static let yyyyMMdd: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
