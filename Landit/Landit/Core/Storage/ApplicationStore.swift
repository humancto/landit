import Foundation
import GRDB

actor ApplicationStore {
    static let shared = ApplicationStore(database: AppDatabase.shared)

    let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    // MARK: - CRUD

    func save(_ application: Application) async throws {
        var mutable = application
        mutable.updatedAt = CachedFormatters.iso8601.string(from: Date())
        // Auto-populate followUpDate = appliedAt + 7 days if missing and status=applied.
        // Defensive: only fill when clearly actionable — never overwrite an existing date.
        if mutable.followUpDate == nil,
           mutable.status == ApplicationStatus.applied.rawValue,
           let appliedAt = mutable.appliedAt,
           let appliedDate = CachedFormatters.iso8601.date(from: appliedAt),
           let next = Calendar.current.date(byAdding: .day, value: 7, to: appliedDate) {
            mutable.followUpDate = CachedFormatters.iso8601.string(from: next)
        }
        let app = mutable
        try await database.dbWriter.write { db in
            try app.save(db)
        }
    }

    func fetch(id: String) async throws -> Application? {
        try await database.dbWriter.read { db in
            try Application.fetchOne(db, key: id)
        }
    }

    func delete(id: String) async throws {
        _ = try await database.dbWriter.write { db in
            try Application.deleteOne(db, key: id)
        }
    }

    /// Store the score and decision together. While the model was running
    /// another task may have scored, removed or advanced this application.
    func saveScoreIfDiscovered(id: String, result: ScoreResult, minimum: Int) async throws -> Bool {
        guard (0...100).contains(result.score) else { throw AIClientError.invalidResponse }
        let encoder = JSONEncoder()
        let overlap = String(decoding: try encoder.encode(result.skillOverlap), as: UTF8.self)
        let missing = String(decoding: try encoder.encode(result.missingSkills), as: UTF8.self)
        let flags = String(decoding: try encoder.encode(result.redFlags), as: UTF8.self)
        let decision: ApplicationStatus = result.score >= minimum ? .matched : .skipped
        return try await database.dbWriter.write { db in
            try Task.checkCancellation()
            let now = CachedFormatters.iso8601.string(from: Date())
            try db.execute(sql: """
                UPDATE applications SET
                    matchScore = ?, reasoning = ?, coverLetter = ?,
                    skillOverlap = ?, missingSkills = ?, redFlags = ?, improveMatch = ?,
                    status = ?, lastActivity = ?, updatedAt = ?
                WHERE id = ? AND status = ? AND isSample = 0
                """, arguments: [
                    result.score, result.reasoning, result.coverLetter, overlap, missing, flags,
                    result.improveMatch, decision.rawValue, now, now, id, ApplicationStatus.discovered.rawValue
                ])
            return db.changesCount == 1
        }
    }

    func updateStatus(id: String, status: ApplicationStatus) async throws {
        try await database.dbWriter.write { [status] db in
            guard var app = try Application.fetchOne(db, key: id) else { return }
            let current = ApplicationStatus(rawValue: app.status) ?? .discovered
            guard current.canTransition(to: status) else {
                throw ApplicationStoreError.invalidTransition(from: current, to: status)
            }
            app.status = status.rawValue
            app.lastActivity = CachedFormatters.iso8601.string(from: Date())
            app.updatedAt = CachedFormatters.iso8601.string(from: Date())
            if status == .applied {
                let now = Date()
                app.appliedAt = CachedFormatters.iso8601.string(from: now)
                // Auto-schedule a follow-up for 7 days out so the app actually
                // shows up in the Follow-ups view — defensive, never overwrites.
                if app.followUpDate == nil,
                   let next = Calendar.current.date(byAdding: .day, value: 7, to: now) {
                    app.followUpDate = CachedFormatters.iso8601.string(from: next)
                }
            }
            try app.update(db)
        }
    }

    // MARK: - Queries

    func fetchAll(
        status: ApplicationStatus? = nil,
        company: String? = nil,
        minScore: Int? = nil,
        search: String? = nil,
        sortBy: SortField = .discoveredAt,
        ascending: Bool = false,
        limit: Int = 50,
        offset: Int = 0,
        includeSample: Bool = true,
        forScoring: Bool = false
    ) async throws -> [Application] {
        try await database.dbWriter.read { db in
            var query = Application.all()
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }

            if let status {
                query = query.filter(Column("status") == status.rawValue)
            }
            if forScoring { query = query.filter(Column("platform") != "himalayas") }
            if let company, !company.isEmpty {
                query = query.filter(Column("company").like("%\(company)%"))
            }
            if let minScore {
                query = query.filter(Column("matchScore") >= minScore)
            }
            if let search, !search.isEmpty {
                query = query.filter(
                    Column("title").like("%\(search)%") ||
                    Column("company").like("%\(search)%") ||
                    Column("location").like("%\(search)%")
                )
            }

            let ordering: SQLOrderingTerm
            switch sortBy {
            case .discoveredAt: ordering = ascending ? Column("discoveredAt").asc : Column("discoveredAt").desc
            case .score: ordering = ascending ? Column("matchScore").asc : Column("matchScore").desc
            case .company: ordering = ascending ? Column("company").asc : Column("company").desc
            case .status: ordering = ascending ? Column("status").asc : Column("status").desc
            case .datePosted: ordering = ascending ? Column("datePosted").asc : Column("datePosted").desc
            case .salary: ordering = ascending ? Column("salaryMax").asc : Column("salaryMax").desc
            }

            return try query.order(ordering).limit(limit, offset: offset).fetchAll(db)
        }
    }

    func count(status: ApplicationStatus? = nil, includeSample: Bool = true) async throws -> Int {
        try await database.dbWriter.read { db in
            var query = Application.all()
            if let status {
                query = query.filter(Column("status") == status.rawValue)
            }
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.fetchCount(db)
        }
    }

    func countAppliedToday() async throws -> Int {
        try await database.dbWriter.read { db in
            let today = CachedFormatters.iso8601.string(from: Calendar.current.startOfDay(for: Date()))
            return try Application
                .filter(Column("status") == ApplicationStatus.applied.rawValue)
                .filter(Column("appliedAt") >= today)
                .fetchCount(db)
        }
    }

    // MARK: - Ignore list

    func isIgnored(title: String, company: String) async throws -> Bool {
        let hash = IgnoreList.makeHash(title: title, company: company)
        return try await database.dbWriter.read { db in
            try IgnoredHash.fetchOne(db, key: hash) != nil
        }
    }

    func addToIgnoreList(title: String, company: String) async throws {
        let hash = IgnoreList.makeHash(title: title, company: company)
        let entry = IgnoredHash(hash: hash, title: title, company: company)
        try await database.dbWriter.write { db in
            try entry.save(db)
        }
    }

    func countIgnored() async throws -> Int {
        try await database.dbWriter.read { db in
            try IgnoredHash.fetchCount(db)
        }
    }

    func clearIgnoreList() async throws -> Int {
        try await database.dbWriter.write { db in
            try IgnoredHash.deleteAll(db)
        }
    }

    func isAlreadySeen(_ id: String) async throws -> Bool {
        try await database.dbWriter.read { db in
            try Application.fetchOne(db, key: id) != nil
        }
    }

    /// Batch check: returns the subset of `ids` that already exist in the applications table.
    func fetchExistingIds(_ ids: Set<String>) async throws -> Set<String> {
        guard !ids.isEmpty else { return [] }
        return try await database.dbWriter.read { db in
            var result = Set<String>()
            // Chunk to stay under SQLite variable limit (999)
            let idArray = Array(ids)
            for chunk in stride(from: 0, to: idArray.count, by: 500).map({ Array(idArray[$0..<min($0 + 500, idArray.count)]) }) {
                let rows = try String.fetchAll(db, sql:
                    "SELECT id FROM applications WHERE id IN (\(chunk.map { _ in "?" }.joined(separator: ",")))",
                    arguments: StatementArguments(chunk)
                )
                result.formUnion(rows)
            }
            return result
        }
    }

    /// Protect existing notes and stages across feeds and manually added jobs.
    /// Compare exact normalized posting links. Similar titles alone aren't enough.
    func previouslyDiscovered(_ jobs: [DiscoveredJob]) async throws -> Set<String> {
        var seen = try await fetchExistingIds(Set(jobs.map(\.id)))
        let candidates = jobs.filter { !seen.contains($0.id) }
        guard !candidates.isEmpty else { return seen }
        let duplicates = try await database.dbWriter.read { db in
            var byURL: [String: Set<String>] = [:]
            for job in candidates {
                for url in [job.url, job.applyUrl].compactMap({ $0 }) where !url.isEmpty {
                    byURL[JobDeduplicator.normalizeURL(url), default: []].insert(job.id)
                }
            }
            var ids = Set<String>()
            guard !byURL.isEmpty else { return ids }
            let rows = try Row.fetchCursor(db, sql: """
                SELECT url, applyUrl FROM applications
                WHERE isSample = 0 AND (url IS NOT NULL OR applyUrl IS NOT NULL)
                """)
            while let row = try rows.next() {
                let url: String? = row["url"]
                let apply: String? = row["applyUrl"]
                for link in [url, apply == url ? nil : apply].compactMap({ $0 }) where !link.isEmpty {
                    if let matches = byURL[JobDeduplicator.normalizeURL(link)] { ids.formUnion(matches) }
                }
            }
            return ids
        }
        seen.formUnion(duplicates)
        return seen
    }

    /// Batch check: returns the subset of `hashes` that exist in the ignore list.
    func fetchIgnoredHashes(_ hashes: Set<String>) async throws -> Set<String> {
        guard !hashes.isEmpty else { return [] }
        return try await database.dbWriter.read { db in
            var result = Set<String>()
            let hashArray = Array(hashes)
            for chunk in stride(from: 0, to: hashArray.count, by: 500).map({ Array(hashArray[$0..<min($0 + 500, hashArray.count)]) }) {
                let rows = try String.fetchAll(db, sql:
                    "SELECT hash FROM ignoredHashes WHERE hash IN (\(chunk.map { _ in "?" }.joined(separator: ",")))",
                    arguments: StatementArguments(chunk)
                )
                result.formUnion(rows)
            }
            return result
        }
    }

    /// Batch save: inserts/updates all applications in a single write transaction.
    func saveAll(_ applications: [Application]) async throws {
        guard !applications.isEmpty else { return }
        let now = CachedFormatters.iso8601.string(from: Date())
        let prepared = applications.map { app -> Application in
            var mutable = app
            mutable.updatedAt = now
            if mutable.followUpDate == nil,
               mutable.status == ApplicationStatus.applied.rawValue,
               let appliedAt = mutable.appliedAt,
               let appliedDate = CachedFormatters.iso8601.date(from: appliedAt),
               let next = Calendar.current.date(byAdding: .day, value: 7, to: appliedDate) {
                mutable.followUpDate = CachedFormatters.iso8601.string(from: next)
            }
            return mutable
        }
        try await database.dbWriter.write { db in
            for app in prepared {
                try app.save(db)
            }
        }
    }

    /// Batch insert used by discovery. Unlike saveAll, this is intentionally
    /// insert-only: a discovery run must never overwrite an existing user's
    /// notes, status, score, or cover letter if a duplicate races the read.
    func insertAll(_ applications: [Application]) async throws {
        guard !applications.isEmpty else { return }
        let now = CachedFormatters.iso8601.string(from: Date())
        let prepared = applications.map { app -> Application in
            var mutable = app
            mutable.updatedAt = now
            return mutable
        }
        try await database.dbWriter.write { db in
            for app in prepared {
                try app.insert(db)
            }
        }
    }

    /// Insert one application without upserting it over an existing record.
    func insert(_ application: Application) async throws {
        var mutable = application
        mutable.updatedAt = CachedFormatters.iso8601.string(from: Date())
        let prepared = mutable
        try await database.dbWriter.write { db in
            try prepared.insert(db)
        }
    }

    // MARK: - Bulk Operations (Housekeeping)

    // Narrow cleanup is for untouched listings. Active stages, personal notes,
    // manually tracked jobs and examples have separate explicit removal paths.
    private static var disposableListings: QueryInterfaceRequest<Application> {
        Application.filter(SampleData.realOnly)
            .filter(Column("platform") != "manual")
            .filter(sql: "COALESCE(notes, '') = '' AND followUpDate IS NULL")
            .filter(["discovered", "skipped", "failed", "ignored", "rejected"].contains(Column("status")))
    }

    func countForCleanup(_ status: ApplicationStatus) async throws -> Int {
        try await database.dbWriter.read { db in
            try Self.disposableListings.filter(Column("status") == status.rawValue).fetchCount(db)
        }
    }

    func deleteByStatus(_ status: ApplicationStatus) async throws -> Int {
        try await database.dbWriter.write { db in
            try Self.disposableListings.filter(Column("status") == status.rawValue).deleteAll(db)
        }
    }

    func deleteBelowScore(_ score: Int) async throws -> Int {
        try await database.dbWriter.write { db in
            try Self.disposableListings
                .filter(Column("matchScore") != nil)
                .filter(Column("matchScore") < score)
                .deleteAll(db)
        }
    }

    func deleteOlderThan(days: Int) async throws -> Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        let cutoffStr = CachedFormatters.iso8601.string(from: cutoff)
        return try await database.dbWriter.write { db in
            try Self.disposableListings.filter(Column("discoveredAt") < cutoffStr).deleteAll(db)
        }
    }

    func countBelowScore(_ score: Int) async throws -> Int {
        try await database.dbWriter.read { db in
            try Self.disposableListings
                .filter(Column("matchScore") != nil)
                .filter(Column("matchScore") < score)
                .fetchCount(db)
        }
    }

    func countOlderThan(days: Int) async throws -> Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        let cutoffStr = CachedFormatters.iso8601.string(from: cutoff)
        return try await database.dbWriter.read { db in
            try Self.disposableListings.filter(Column("discoveredAt") < cutoffStr).fetchCount(db)
        }
    }

    func deleteAll() async throws -> Int {
        try await database.dbWriter.write { db in
            try Application.deleteAll(db)
        }
    }

    func countUnscored(includeSample: Bool = true) async throws -> Int {
        try await database.dbWriter.read { db in
            var query = Application
                .filter(Column("matchScore") == nil)
                .filter(Column("platform") != "himalayas")
                .filter(Column("status") == ApplicationStatus.discovered.rawValue)
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.fetchCount(db)
        }
    }

    func countOverdueFollowUps(includeSample: Bool = true) async throws -> Int {
        let now = CachedFormatters.iso8601.string(from: Date())
        return try await database.dbWriter.read { db in
            var query = Application
                .filter(Column("followUpDate") != nil)
                .filter(Column("followUpDate") <= now)
                .filter(Column("status") == ApplicationStatus.applied.rawValue || Column("status") == ApplicationStatus.interviewing.rawValue)
            if !includeSample {
                query = query.filter(SampleData.realOnly)
            }
            return try query.fetchCount(db)
        }
    }

    enum SortField: Hashable {
        case discoveredAt, score, company, status, datePosted, salary
    }

}

enum ApplicationStoreError: Error, LocalizedError {
    case invalidTransition(from: ApplicationStatus, to: ApplicationStatus)

    var errorDescription: String? {
        switch self {
        case .invalidTransition(let from, let to):
            return "Cannot transition from \(from.displayName) to \(to.displayName)"
        }
    }
}
