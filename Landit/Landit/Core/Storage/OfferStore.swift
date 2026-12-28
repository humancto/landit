import Foundation
import GRDB

actor OfferStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func save(_ offer: Offer) async throws {
        var mutable = offer
        if mutable.applicationId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            mutable.applicationId = nil
        }
        if mutable.company?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            mutable.company = nil
        }
        mutable.updatedAt = CachedFormatters.iso8601.string(from: Date())
        let o = mutable
        try await database.dbWriter.write { db in
            try o.save(db)
        }
    }

    func fetch(id: String) async throws -> Offer? {
        try await database.dbWriter.read { db in
            try Offer.fetchOne(db, key: id)
        }
    }

    func fetchForApplication(_ applicationId: String) async throws -> [Offer] {
        try await database.dbWriter.read { db in
            try Offer
                .filter(Column("applicationId") == applicationId)
                .fetchAll(db)
        }
    }

    func fetchAll(includeSample: Bool = true) async throws -> [Offer] {
        try await database.dbWriter.read { db in
            var query = Offer.order(Column("createdAt").desc)
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.fetchAll(db)
        }
    }

    func delete(id: String) async throws {
        _ = try await database.dbWriter.write { db in
            try Offer.deleteOne(db, key: id)
        }
    }
}
