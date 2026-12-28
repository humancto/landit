import Foundation
import GRDB

// MARK: - Store

actor PrepNoteStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func fetchAll(includeSample: Bool = true) async throws -> [PrepNote] {
        try await database.dbWriter.read { db in
            var query = PrepNote.order(Column("updatedAt").desc)
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.fetchAll(db)
        }
    }

    func save(_ note: PrepNote) async throws {
        try await database.dbWriter.write { db in
            try note.save(db)
        }
    }

    func delete(id: String) async throws {
        _ = try await database.dbWriter.write { db in
            try PrepNote.deleteOne(db, key: id)
        }
    }
}
