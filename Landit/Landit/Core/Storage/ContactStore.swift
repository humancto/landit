import Foundation
import GRDB

actor ContactStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func save(_ contact: Contact) async throws {
        var mutable = contact
        mutable.updatedAt = CachedFormatters.iso8601.string(from: Date())
        let c = mutable
        try await database.dbWriter.write { db in
            try c.save(db)
        }
    }

    func fetch(id: String) async throws -> Contact? {
        try await database.dbWriter.read { db in
            try Contact.fetchOne(db, key: id)
        }
    }

    func delete(id: String) async throws {
        _ = try await database.dbWriter.write { db in
            try Contact.deleteOne(db, key: id)
        }
    }

    func fetchAll(includeSample: Bool = true) async throws -> [Contact] {
        try await database.dbWriter.read { db in
            var query = Contact.order(Column("name").asc)
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.fetchAll(db)
        }
    }

    func fetchByCompany(_ company: String) async throws -> [Contact] {
        try await database.dbWriter.read { db in
            try Contact
                .filter(Column("company").like("%\(company)%"))
                .order(Column("name").asc)
                .fetchAll(db)
        }
    }

    func count() async throws -> Int {
        try await database.dbWriter.read { db in
            try Contact.fetchCount(db)
        }
    }

}
