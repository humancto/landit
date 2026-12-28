import Foundation
import GRDB

/// The execution mode used for a supervised application attempt.
///
/// Both modes are human-in-the-loop. They may prepare a form, but neither
/// mode is allowed to submit an application without the user's interaction.
enum ApplicationExecutionMode: String, Codable, Sendable {
    case assistWebView = "assist_webview"
    case playwright
}

enum ApplicationPacketStatus: String, Codable, Sendable {
    case ready
    case opened
    case completed
    case discarded
}

enum ApplicationExecutionStatus: String, Codable, Sendable {
    case started
    case filled
    case awaitingReview = "awaiting_review"
    case submissionDetected = "submission_detected"
    case submitted
    case cancelled
    case failed
}

/// A reproducible snapshot of the answers and files used for one application.
///
/// The profile remains the source of truth for future applications. This
/// snapshot exists so a later audit can answer exactly what Landit attempted
/// to fill, even if the user edits their answer vault afterwards.
struct ApplicationPacket: Codable, Identifiable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    var id: String
    var applicationId: String
    var version: Int
    var status: String
    var answersJSON: String
    var resumePath: String?
    var coverLetterPath: String?
    var createdAt: String
    var reviewedAt: String?
    var approvedAt: String?

    static let databaseTableName = "applicationPackets"

    static func new(
        applicationId: String,
        version: Int,
        answers: ApplicationAnswers,
        createdAt: Date = Date()
    ) -> ApplicationPacket {
        ApplicationPacket(
            id: UUID().uuidString,
            applicationId: applicationId,
            version: version,
            status: ApplicationPacketStatus.ready.rawValue,
            answersJSON: answers.asCommonAnswersJSON(),
            resumePath: answers.resumePath,
            coverLetterPath: answers.coverLetterPath,
            createdAt: CachedFormatters.iso8601.string(from: createdAt),
            reviewedAt: nil,
            approvedAt: nil
        )
    }
}

/// Durable state for one supervised browser execution.
///
/// Field lists are stored as JSON because ATS field names are source-specific
/// and can change between postings. No page contents or credentials are
/// persisted here; only local operational metadata is recorded.
struct ApplicationExecution: Codable, Identifiable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    var id: String
    var applicationId: String
    var packetId: String
    var mode: String
    var ats: String
    var sourceURL: String
    var status: String
    var startedAt: String
    var finishedAt: String?
    var filledCount: Int
    var filledFieldsJSON: String
    var skippedFieldsJSON: String
    var observedURL: String?
    var errorMessage: String?
    var userApproved: Bool

    static let databaseTableName = "applicationExecutionAttempts"

    static func new(
        applicationId: String,
        packetId: String,
        mode: ApplicationExecutionMode,
        ats: ATSKind,
        sourceURL: URL,
        startedAt: Date = Date()
    ) -> ApplicationExecution {
        ApplicationExecution(
            id: UUID().uuidString,
            applicationId: applicationId,
            packetId: packetId,
            mode: mode.rawValue,
            ats: ats.rawValue,
            sourceURL: sourceURL.absoluteString,
            status: ApplicationExecutionStatus.started.rawValue,
            startedAt: CachedFormatters.iso8601.string(from: startedAt),
            finishedAt: nil,
            filledCount: 0,
            filledFieldsJSON: "[]",
            skippedFieldsJSON: "[]",
            observedURL: nil,
            errorMessage: nil,
            userApproved: false
        )
    }

    var filledFields: [String] { Self.decodeStringArray(filledFieldsJSON) }
    var skippedFields: [String] { Self.decodeStringArray(skippedFieldsJSON) }

    private static func decodeStringArray(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let values = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return values
    }

    static func encodeStringArray(_ values: [String]) -> String {
        guard let data = try? JSONEncoder().encode(values),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}

/// The result of a local, deterministic preflight before a browser is opened.
struct ApplicationPreflightReport: Sendable, Equatable {
    let warnings: [String]
    let errors: [String]

    var canOpen: Bool { errors.isEmpty }
}

extension ApplicationAnswers {
    /// Checks only facts Landit can verify locally. Missing answers are
    /// warnings because the user may still fill them manually in the browser.
    func preflight(fileManager: FileManager = .default) -> ApplicationPreflightReport {
        var warnings: [String] = []
        var errors: [String] = []

        if firstName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            warnings.append("First name is missing")
        }
        if lastName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            warnings.append("Last name is missing")
        }

        let email = email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if email.isEmpty {
            warnings.append("Email is missing")
        } else if !email.contains("@") || email.contains(" ") {
            errors.append("Email does not look valid")
        }

        if let resumePath, !resumePath.isEmpty {
            if !fileManager.fileExists(atPath: resumePath) {
                warnings.append("Resume file was not found at the saved path")
            }
        } else {
            warnings.append("Resume file is not configured")
        }

        if authorizedToWork == nil || requireSponsorship == nil {
            warnings.append("Work authorization answers are incomplete")
        }

        return ApplicationPreflightReport(warnings: warnings, errors: errors)
    }
}

/// Local persistence for packet snapshots and supervised execution history.
actor ApplicationExecutionStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func createPacket(applicationId: String, answers: ApplicationAnswers) async throws -> ApplicationPacket {
        let nextVersion = try await database.dbWriter.read { db in
            (try Int.fetchOne(
                db,
                sql: "SELECT MAX(version) FROM applicationPackets WHERE applicationId = ?",
                arguments: [applicationId]
            ) ?? 0) + 1
        }
        let packet = ApplicationPacket.new(applicationId: applicationId, version: nextVersion, answers: answers)
        try await database.dbWriter.write { db in
            try packet.insert(db)
        }
        return packet
    }

    func startExecution(
        applicationId: String,
        packet: ApplicationPacket,
        mode: ApplicationExecutionMode,
        ats: ATSKind,
        sourceURL: URL
    ) async throws -> ApplicationExecution {
        guard packet.applicationId == applicationId else {
            throw ApplicationExecutionStoreError.packetMismatch
        }
        guard ATSDetector.isCompatibleApplicationURL(sourceURL, with: ats) else {
            throw ApplicationExecutionStoreError.invalidURL
        }

        var mutablePacket = packet
        mutablePacket.status = ApplicationPacketStatus.opened.rawValue
        mutablePacket.reviewedAt = CachedFormatters.iso8601.string(from: Date())
        let packetToSave = mutablePacket

        let execution = ApplicationExecution.new(
            applicationId: applicationId,
            packetId: packet.id,
            mode: mode,
            ats: ats,
            sourceURL: sourceURL
        )
        try await database.dbWriter.write { db in
            try packetToSave.update(db)
            try execution.insert(db)
        }
        return execution
    }

    func markFilled(id: String, filledCount: Int, filledFields: [String], skippedFields: [String], observedURL: String?) async {
        await updateExecution(
            id: id,
            status: .awaitingReview,
            filledCount: filledCount,
            filledFields: filledFields,
            skippedFields: skippedFields,
            observedURL: observedURL,
            errorMessage: nil,
            finished: false,
            userApproved: false
        )
    }

    /// Records a possible confirmation page without treating it as user
    /// approval. A heuristic can be wrong; only confirmSubmitted may mark the
    /// execution as submitted/applied.
    func markSubmissionDetected(id: String, observedURL: String?) async {
        await updateExecution(
            id: id,
            status: .submissionDetected,
            filledCount: nil,
            filledFields: nil,
            skippedFields: nil,
            observedURL: observedURL,
            errorMessage: nil,
            finished: false,
            userApproved: false
        )
    }

    /// Explicit user confirmation is the only operation that authorizes the
    /// durable application status to become submitted/applied.
    func confirmSubmitted(id: String, observedURL: String?) async {
        await updateExecution(
            id: id,
            status: .submitted,
            filledCount: nil,
            filledFields: nil,
            skippedFields: nil,
            observedURL: observedURL,
            errorMessage: nil,
            finished: true,
            userApproved: true
        )
        do {
            try await database.dbWriter.write { db in
                guard let execution = try ApplicationExecution.fetchOne(db, key: id) else { return }
                try db.execute(
                    sql: "UPDATE applicationPackets SET status = ?, approvedAt = ? WHERE id = ?",
                    arguments: [
                        ApplicationPacketStatus.completed.rawValue,
                        CachedFormatters.iso8601.string(from: Date()),
                        execution.packetId,
                    ]
                )
            }
        } catch {
            print("[ApplicationExecutionStore] markSubmitted packet update failed: code \((error as NSError).code)")
        }
    }

    func markCancelled(id: String) async {
        do {
            try await database.dbWriter.write { db in
                guard var execution = try ApplicationExecution.fetchOne(db, key: id) else { return }
                let current = ApplicationExecutionStatus(rawValue: execution.status)
                guard current == .started || current == .filled || current == .awaitingReview else { return }
                execution.status = ApplicationExecutionStatus.cancelled.rawValue
                execution.finishedAt = CachedFormatters.iso8601.string(from: Date())
                execution.errorMessage = nil
                execution.userApproved = false
                try execution.update(db)
            }
        } catch {
            print("[ApplicationExecutionStore] markCancelled failed: code \((error as NSError).code)")
        }
    }

    func markFailed(id: String, errorMessage: String) async {
        await updateExecution(
            id: id,
            status: .failed,
            filledCount: nil,
            filledFields: nil,
            skippedFields: nil,
            observedURL: nil,
            errorMessage: errorMessage,
            finished: true,
            userApproved: false
        )
    }

    func fetchLatestExecution(applicationId: String) async -> ApplicationExecution? {
        try? await database.dbWriter.read { db in
            try ApplicationExecution
                .filter(Column("applicationId") == applicationId)
                .order(Column("startedAt").desc)
                .fetchOne(db)
        }
    }

    private func updateExecution(
        id: String,
        status: ApplicationExecutionStatus,
        filledCount: Int?,
        filledFields: [String]?,
        skippedFields: [String]?,
        observedURL: String?,
        errorMessage: String?,
        finished: Bool,
        userApproved: Bool
    ) async {
        do {
            try await database.dbWriter.write { db in
                guard var execution = try ApplicationExecution.fetchOne(db, key: id) else { return }
                execution.status = status.rawValue
                if let filledCount { execution.filledCount = filledCount }
                if let filledFields { execution.filledFieldsJSON = ApplicationExecution.encodeStringArray(filledFields) }
                if let skippedFields { execution.skippedFieldsJSON = ApplicationExecution.encodeStringArray(skippedFields) }
                if let observedURL { execution.observedURL = observedURL }
                execution.errorMessage = errorMessage
                execution.userApproved = userApproved
                if finished {
                    execution.finishedAt = CachedFormatters.iso8601.string(from: Date())
                }
                try execution.update(db)
            }
        } catch {
            print("[ApplicationExecutionStore] updateExecution failed: code \((error as NSError).code)")
        }
    }
}

enum ApplicationExecutionStoreError: Error, LocalizedError {
    case invalidURL
    case packetMismatch

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Application URL must be HTTPS and belong to the selected maintained ATS."
        case .packetMismatch:
            return "Application packet does not belong to this application."
        }
    }
}

/// Append-only, privacy-aware field audit entry. Sensitive values should be
/// represented by a hash or redaction policy rather than clear text.
struct ApplicationFieldAudit: Codable, Identifiable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    var id: String
    var entityType: String
    var entityId: String
    var applicationId: String?
    var fieldName: String
    var operation: String
    var oldValueJSON: String?
    var newValueJSON: String?
    var valuePolicy: String
    var oldValueHash: String?
    var newValueHash: String?
    var actor: String
    var source: String
    var correlationId: String?
    var changedAt: String

    static let databaseTableName = "applicationFieldAudit"

    static func new(
        entityType: String,
        entityId: String,
        applicationId: String? = nil,
        fieldName: String,
        operation: String,
        actor: String,
        source: String = "",
        correlationId: String? = nil,
        valuePolicy: String = "clear",
        oldValueJSON: String? = nil,
        newValueJSON: String? = nil,
        oldValueHash: String? = nil,
        newValueHash: String? = nil
    ) -> ApplicationFieldAudit {
        ApplicationFieldAudit(
            id: UUID().uuidString,
            entityType: entityType,
            entityId: entityId,
            applicationId: applicationId,
            fieldName: fieldName,
            operation: operation,
            oldValueJSON: oldValueJSON,
            newValueJSON: newValueJSON,
            valuePolicy: valuePolicy,
            oldValueHash: oldValueHash,
            newValueHash: newValueHash,
            actor: actor,
            source: source,
            correlationId: correlationId,
            changedAt: CachedFormatters.iso8601.string(from: Date())
        )
    }
}

/// Current source freshness state for one legacy application/job row.
struct JobFreshness: Codable, Identifiable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    var applicationId: String
    var canonicalKey: String
    var source: String
    var firstSeenAt: String
    var lastSeenAt: String?
    var lastCheckedAt: String?
    var lastSuccessfulFetchAt: String?
    var sourceUpdatedAt: String?
    var expiresAt: String?
    var nextCheckAt: String?
    var freshnessStatus: String
    var contentHash: String?
    var consecutiveFailures: Int
    var lastError: String?
    var updatedAt: String

    var id: String { applicationId }

    static let databaseTableName = "jobFreshness"

    static func new(applicationId: String, source: String, seenAt: Date = Date()) -> JobFreshness {
        let timestamp = CachedFormatters.iso8601.string(from: seenAt)
        return JobFreshness(
            applicationId: applicationId,
            canonicalKey: applicationId,
            source: source,
            firstSeenAt: timestamp,
            lastSeenAt: timestamp,
            lastCheckedAt: timestamp,
            lastSuccessfulFetchAt: timestamp,
            sourceUpdatedAt: nil,
            expiresAt: nil,
            nextCheckAt: nil,
            freshnessStatus: "fresh",
            contentHash: nil,
            consecutiveFailures: 0,
            lastError: nil,
            updatedAt: timestamp
        )
    }
}

/// Read/write helpers for the new local agent foundation tables.
actor ApplicationAgentFoundationStore {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func saveAudit(_ entry: ApplicationFieldAudit) async throws {
        try await database.dbWriter.write { db in
            try entry.insert(db)
        }
    }

    func fetchAudit(entityType: String, entityId: String) async throws -> [ApplicationFieldAudit] {
        try await database.dbWriter.read { db in
            try ApplicationFieldAudit
                .filter(Column("entityType") == entityType && Column("entityId") == entityId)
                .order(Column("changedAt").asc)
                .fetchAll(db)
        }
    }

    func saveFreshness(_ freshness: JobFreshness) async throws {
        try await database.dbWriter.write { db in
            try freshness.save(db)
        }
    }

    func fetchFreshness(applicationId: String) async throws -> JobFreshness? {
        try await database.dbWriter.read { db in
            try JobFreshness.fetchOne(db, key: applicationId)
        }
    }
}
