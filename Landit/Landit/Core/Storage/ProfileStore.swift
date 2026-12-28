import Foundation
import GRDB

actor ProfileStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func fetch() async throws -> UserProfile? {
        try await database.dbWriter.read { db in
            try UserProfile.fetchOne(db, key: 1)
        }
    }

    func setMinimumScore(_ score: Int) async throws {
        try await database.dbWriter.write { db in
            try db.execute(sql: "UPDATE \(UserProfile.databaseTableName) SET minMatchScore = ? WHERE id = 1", arguments: [score])
            guard db.changesCount == 1 else { throw RecordError.recordNotFound(databaseTableName: UserProfile.databaseTableName, key: ["id": 1.databaseValue]) }
        }
    }

    func save(_ profile: UserProfile) async throws {
        try await database.dbWriter.write { db in
            try profile.update(db)
        }
    }
}
