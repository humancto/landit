import Foundation
import GRDB

/// Persistence for follow-up email drafts. All writes are defensive —
/// callers can `try?` without corrupting state, and reads return empty
/// arrays on failure so the UI never crashes.
actor FollowUpAttemptStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func save(_ attempt: FollowUpAttempt) async throws {
        try await database.dbWriter.write { db in
            try attempt.save(db)
        }
    }

    func fetch(id: String) async -> FollowUpAttempt? {
        do {
            return try await database.dbWriter.read { db in
                try FollowUpAttempt.fetchOne(db, key: id)
            }
        } catch {
            print("[FollowUpAttemptStore] fetch(id:) failed: code \((error as NSError).code)")
            return nil
        }
    }

    func fetchAll(applicationId: String? = nil) async -> [FollowUpAttempt] {
        do {
            return try await database.dbWriter.read { db in
                if let applicationId {
                    return try FollowUpAttempt
                        .filter(Column("applicationId") == applicationId)
                        .order(Column("draftedAt").desc)
                        .fetchAll(db)
                }
                return try FollowUpAttempt
                    .order(Column("draftedAt").desc)
                    .fetchAll(db)
            }
        } catch {
            print("[FollowUpAttemptStore] fetchAll failed: code \((error as NSError).code)")
            return []
        }
    }

    /// Most recent *open* (drafted or opened) attempt waiting on user confirmation.
    func pendingConfirmation() async -> FollowUpAttempt? {
        do {
            return try await database.dbWriter.read { db in
                try FollowUpAttempt
                    .filter(
                        Column("status") == FollowUpAttempt.Status.drafted.rawValue ||
                        Column("status") == FollowUpAttempt.Status.opened.rawValue
                    )
                    .order(Column("draftedAt").desc)
                    .fetchOne(db)
            }
        } catch {
            print("[FollowUpAttemptStore] pendingConfirmation failed: code \((error as NSError).code)")
            return nil
        }
    }

    func markOpened(id: String) async {
        do {
            try await database.dbWriter.write { db in
                guard var attempt = try FollowUpAttempt.fetchOne(db, key: id) else { return }
                attempt.status = FollowUpAttempt.Status.opened.rawValue
                attempt.openedAt = CachedFormatters.iso8601.string(from: Date())
                try attempt.update(db)
            }
        } catch {
            print("[FollowUpAttemptStore] markOpened failed: code \((error as NSError).code)")
        }
    }

    func markSent(id: String) async {
        do {
            try await database.dbWriter.write { db in
                guard var attempt = try FollowUpAttempt.fetchOne(db, key: id) else { return }
                attempt.status = FollowUpAttempt.Status.sent.rawValue
                attempt.userConfirmed = true
                attempt.confirmedSentAt = CachedFormatters.iso8601.string(from: Date())
                try attempt.update(db)
            }
        } catch {
            print("[FollowUpAttemptStore] markSent failed: code \((error as NSError).code)")
        }
    }

    func markDiscarded(id: String) async {
        do {
            try await database.dbWriter.write { db in
                guard var attempt = try FollowUpAttempt.fetchOne(db, key: id) else { return }
                attempt.status = FollowUpAttempt.Status.discarded.rawValue
                try attempt.update(db)
            }
        } catch {
            print("[FollowUpAttemptStore] markDiscarded failed: code \((error as NSError).code)")
        }
    }

    /// Total number of attempts that the user confirmed as sent — great stat
    /// for the Follow-ups dashboard header.
    func countSent() async -> Int {
        do {
            return try await database.dbWriter.read { db in
                try FollowUpAttempt
                    .filter(Column("status") == FollowUpAttempt.Status.sent.rawValue)
                    .fetchCount(db)
            }
        } catch {
            print("[FollowUpAttemptStore] countSent failed: code \((error as NSError).code)")
            return 0
        }
    }
}
