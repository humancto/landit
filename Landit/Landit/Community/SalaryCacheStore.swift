import Foundation
import GRDB

struct SalaryCacheEntry: Codable, Identifiable, Sendable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "salaryCache"

    var id: String
    var role: String
    var blsLabel: String
    var blsMean: Int?
    var blsP25: Int?
    var blsMedian: Int?
    var blsP75: Int?
    var blsP90: Int?
    var blsYear: String?
    var h1bCount: Int?
    var h1bAverage: Int?
    var h1bMedian: Int?
    var h1bP25: Int?
    var h1bP75: Int?
    var h1bMin: Int?
    var h1bMax: Int?
    var h1bYear: String?
    var fetchedAt: String

    var bls: BLSSalaryData? {
        guard let median = blsMedian else { return nil }
        return BLSSalaryData(
            mean: blsMean ?? median,
            p25: blsP25 ?? Int(Double(median) * 0.8),
            median: median,
            p75: blsP75 ?? Int(Double(median) * 1.25),
            p90: blsP90 ?? Int(Double(median) * 1.5),
            year: blsYear ?? "2024"
        )
    }

    var h1b: H1BSalaryData? {
        guard let count = h1bCount, count > 0, let median = h1bMedian else { return nil }
        return H1BSalaryData(
            title: role,
            count: count,
            average: h1bAverage ?? median,
            median: median,
            p25: h1bP25 ?? median,
            p75: h1bP75 ?? median,
            min: h1bMin ?? median,
            max: h1bMax ?? median,
            year: h1bYear ?? "2024"
        )
    }

    var toInsight: SalaryInsight {
        SalaryInsight(role: role, blsLabel: blsLabel, bls: bls, h1b: h1b)
    }

    static func from(insight: SalaryInsight) -> SalaryCacheEntry {
        SalaryCacheEntry(
            id: insight.role.lowercased(),
            role: insight.role,
            blsLabel: insight.blsLabel,
            blsMean: insight.bls?.mean,
            blsP25: insight.bls?.p25,
            blsMedian: insight.bls?.median,
            blsP75: insight.bls?.p75,
            blsP90: insight.bls?.p90,
            blsYear: insight.bls?.year,
            h1bCount: insight.h1b?.count,
            h1bAverage: insight.h1b?.average,
            h1bMedian: insight.h1b?.median,
            h1bP25: insight.h1b?.p25,
            h1bP75: insight.h1b?.p75,
            h1bMin: insight.h1b?.min,
            h1bMax: insight.h1b?.max,
            h1bYear: insight.h1b?.year,
            fetchedAt: CachedFormatters.iso8601.string(from: Date())
        )
    }
}

actor SalaryCacheStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func fetchAll() async throws -> [SalaryCacheEntry] {
        try await database.dbWriter.read { db in
            try SalaryCacheEntry.fetchAll(db)
        }
    }

    func save(_ entries: [SalaryCacheEntry]) async throws {
        try await database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM salaryCache")
            for entry in entries {
                try entry.save(db)
            }
        }
    }

    func lastFetchDate() async throws -> Date? {
        let entry = try await database.dbWriter.read { db in
            try SalaryCacheEntry.order(Column("fetchedAt").desc).fetchOne(db)
        }
        guard let dateStr = entry?.fetchedAt else { return nil }
        return CachedFormatters.iso8601.date(from: dateStr)
    }
}
