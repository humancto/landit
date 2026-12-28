import Foundation
import GRDB

/// Describes a launch where the on-disk database could not be opened or
/// migrated and was moved aside so the app could start with an empty one.
struct RecoveryInfo: Sendable, Equatable {
    /// Directory holding the preserved original database files.
    let directory: URL
    /// Description of the error that triggered the recovery.
    let error: String
}

actor AppDatabase {
    let dbWriter: any DatabaseWriter
    /// Non-nil when this launch rebuilt the database after a failure. Set
    /// once at init; readable without hopping onto the actor.
    nonisolated let recovery: RecoveryInfo?

    init(_ dbWriter: any DatabaseWriter, recovery: RecoveryInfo? = nil) throws {
        self.dbWriter = dbWriter
        self.recovery = recovery
        try Self.makeMigrator().migrate(dbWriter)
    }

    /// Shared singleton for the app
    nonisolated static let shared: AppDatabase = {
        do {
            return try makeDefault()
        } catch {
            do {
                return try recoverDefault(after: error)
            } catch {
                fatalError("Database initialization failed and recovery was unsuccessful: code \((error as NSError).code)")
            }
        }
    }()

    /// In-memory database for testing
    static func makeEmpty() throws -> AppDatabase {
        let dbQueue = try DatabaseQueue(configuration: Self.makeConfiguration())
        return try AppDatabase(dbQueue)
    }

    /// On-disk database at the default app support path
    static func makeDefault() throws -> AppDatabase {
        let url = try Self.databaseURL()
        // Migrate from sandbox path if needed (sandbox was disabled for Process() support)
        Self.migrateFromSandboxIfNeeded(to: url)
        return try openDefault(at: url)
    }

    /// Preserves a corrupt or incompatible database before rebuilding it. A
    /// failed migration should not make the whole app unusable, and keeping
    /// the original files gives support a recoverable copy of user data.
    private static func recoverDefault(after error: Error) throws -> AppDatabase {
        let url = try Self.databaseURL()
        let fm = FileManager.default
        let recoveryDirectory = url.deletingLastPathComponent()
            .appendingPathComponent("Recovery-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: recoveryDirectory, withIntermediateDirectories: true)

        var movedFiles = 0
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: url.path + suffix)
            guard fm.fileExists(atPath: source.path) else { continue }
            let destination = recoveryDirectory.appendingPathComponent(source.lastPathComponent)
            try fm.moveItem(at: source, to: destination)
            movedFiles += 1
        }
        print("[Database] Rebuilding after initialization failure (code \((error as NSError).code)); preserved \(movedFiles) file(s)")

        let info = RecoveryInfo(directory: recoveryDirectory, error: error.localizedDescription)
        return try openDefault(at: url, recovery: info)
    }

    private static func openDefault(at url: URL, recovery: RecoveryInfo? = nil) throws -> AppDatabase {
        // Set restrictive umask so DB, WAL, and SHM files are created 0600 from birth
        let previousUmask = umask(0o077)
        defer { umask(previousUmask) }
        let dbPool = try DatabasePool(path: url.path, configuration: Self.makeConfiguration())
        // Verify and enforce permissions on every launch
        Self.hardenFilePermissions(dbURL: url)
        if let backups = try? Self.backupsDirectoryURL() {
            Self.preMigrationBackupIfNeeded(pool: dbPool, directory: backups)
        }
        return try AppDatabase(dbPool, recovery: recovery)
    }

    /// Before an upgrade runs pending migrations on an existing database,
    /// snapshot it. Runs during `AppDatabase.shared` initialization, before
    /// anything else can reach the database, so it skips the backup gate.
    /// Uses `quick_check` (not the full integrity_check) to keep the first
    /// launch after an update fast. A failure is logged and never blocks the
    /// open: `recoverDefault` still preserves the files if migration fails.
    ///
    /// This runs synchronously on whichever thread first touches
    /// `AppDatabase.shared` (usually main, at launch), and only on the first
    /// launch after an update that adds a migration. Measured cost of copy +
    /// quick_check (release build, Apple Silicon SSD, warm cache): 53 MB in
    /// 0.19 s, 264 MB in 0.6 s, 1 GB in 1.4 s. Typical Landit databases are
    /// well under 50 MB (recordings and documents live outside SQLite). If
    /// databases grow toward the GB range, move the first database touch off
    /// the main thread before shipping the next migration.
    @discardableResult
    static func preMigrationBackupIfNeeded(pool: any DatabaseWriter, directory: URL) -> BackupInfo? {
        let migrator = makeMigrator()
        do {
            let (pending, fresh) = try pool.read { db in
                (try !migrator.hasCompletedMigrations(db), try migrator.appliedIdentifiers(db).isEmpty)
            }
            guard pending, !fresh else { return nil }
            return try DatabaseBackupManager(dbWriter: pool, directory: directory)
                ._createBackup(kind: .preMigration, verification: .quick)
        } catch {
            print("[Database] Pre-migration backup failed: code \((error as NSError).code)")
            return nil
        }
    }

    /// If the non-sandbox DB is empty/missing but a sandbox DB exists with data, copy it over.
    /// This handles the transition from sandboxed → unsandboxed builds.
    static func migrateFromSandboxIfNeeded(to destURL: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let fm = FileManager.default
        // Old sandbox path
        let sandboxDB = home
            .appendingPathComponent("Library/Containers/com.landit.app/Data/Library/Application Support/Landit/landit.sqlite")

        guard fm.fileExists(atPath: sandboxDB.path) else { return }

        let dir = destURL.deletingLastPathComponent()
        do {
            // An unreadable destination must go through normal launch recovery.
            // Never treat an open, schema or query failure as evidence of emptiness.
            if fm.fileExists(atPath: destURL.path) {
                var config = Configuration()
                config.readonly = true
                let current = try DatabaseQueue(path: destURL.path, configuration: config)
                let empty = try current.read { db -> Bool in
                    let tables = try String.fetchAll(db, sql: """
                        SELECT name FROM sqlite_master
                        WHERE type = 'table' AND name NOT GLOB 'sqlite_*'
                        """)
                    for table in tables {
                        let quoted = "\"\(table.replacingOccurrences(of: "\"", with: "\"\""))\""
                        if try Int.fetchOne(db, sql: "SELECT 1 FROM \(quoted) LIMIT 1") != nil {
                            return false
                        }
                    }
                    return true
                }
                try current.close()
                guard empty else { return }
            }

            // SQLite backs up a coherent snapshot including committed WAL pages.
            // No database, journal or sidecar is ever unlinked by this migration.
            var config = Configuration()
            config.readonly = true
            let source = try DatabaseQueue(path: sandboxDB.path, configuration: config)
            guard try source.read({ try Self.quickCheckRows($0) }) == ["ok"] else { return }
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            let previousUmask = umask(0o077)
            defer { umask(previousUmask) }
            let destination = try DatabaseQueue(path: destURL.path, configuration: Self.makeConfiguration())
            try source.backup(to: destination)
            try destination.close()
            try source.close()
            rewriteSandboxPaths(dbPath: destURL.path, home: home, newAppSupport: dir)
        } catch {
            print("[Database] Skipped sandbox migration (code \((error as NSError).code))")
            return
        }

        // Also migrate documents directory
        let sandboxDocs = home
            .appendingPathComponent("Library/Containers/com.landit.app/Data/Library/Application Support/Landit/documents")
        let destDocs = dir.appendingPathComponent("documents", isDirectory: true)
        if fm.fileExists(atPath: sandboxDocs.path) && !fm.fileExists(atPath: destDocs.path) {
            try? fm.copyItem(at: sandboxDocs, to: destDocs)
            print("[Database] Migrated sandbox documents directory")
        }

        // Also copy resume files from sandbox containers
        let sandboxAppData = home.appendingPathComponent("Library/Containers/com.landit.app/Data/Library/Application Support")
        let resumes1 = sandboxAppData.appendingPathComponent("Landit/resumes")
        let resumes2 = sandboxAppData.appendingPathComponent("com.landit.app/resumes")
        let destResumes = dir.appendingPathComponent("resumes", isDirectory: true)
        if !fm.fileExists(atPath: destResumes.path) {
            if fm.fileExists(atPath: resumes1.path) {
                try? fm.copyItem(at: resumes1, to: destResumes)
            } else if fm.fileExists(atPath: resumes2.path) {
                try? fm.copyItem(at: resumes2, to: destResumes)
            }
        }
    }

    /// Rewrite file paths stored in DB that point to the old sandbox container location.
    private static func rewriteSandboxPaths(dbPath: String, home: URL, newAppSupport: URL) {
        guard let db = try? DatabaseQueue(path: dbPath) else { return }
        let containerPrefix = home.appendingPathComponent("Library/Containers/com.landit.app/Data/Library/Application Support").path
        let newPrefix = newAppSupport.deletingLastPathComponent().path

        do {
            try db.write { db in
                // Update document file paths
                try db.execute(
                    sql: "UPDATE documents SET filePath = REPLACE(filePath, ?, ?) WHERE filePath LIKE ?",
                    arguments: [containerPrefix, newPrefix, containerPrefix + "%"]
                )
                // Update resume path in user profile
                try db.execute(
                    sql: "UPDATE userProfile SET resumePath = REPLACE(resumePath, ?, ?) WHERE resumePath LIKE ?",
                    arguments: [containerPrefix, newPrefix, containerPrefix + "%"]
                )
                print("[Database] Rewrote sandbox file paths to non-sandbox paths")
            }
        } catch {
            print("[Database] Path rewrite failed: code \((error as NSError).code)")
        }
    }

    /// Connection configuration shared by the live database, backup staging
    /// copies and test fixtures.
    static func makeConfiguration() -> Configuration {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.prepareDatabase { db in
            // Keep temp tables in memory to avoid leaking sensitive data to temp files on disk
            try db.execute(sql: "PRAGMA temp_store = MEMORY")
            #if DEBUG
            if ProcessInfo.processInfo.environment["LANDIT_SQL_TRACE"] == "1" {
                db.trace { print("SQL: \($0)") }
            }
            #endif
        }
        return config
    }

    /// Enforce restrictive permissions on the database directory and files.
    /// Called on every launch to catch drift from backups, migrations, or manual changes.
    private static func hardenFilePermissions(dbURL: URL) {
        let fm = FileManager.default
        let dir = dbURL.deletingLastPathComponent()

        // Directory: 0700 (owner rwx only)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        // DB file + WAL + SHM: 0600 (owner rw only)
        let dbPath = dbURL.path
        for suffix in ["", "-wal", "-shm"] {
            let path = dbPath + suffix
            if fm.fileExists(atPath: path) {
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            }
        }

        // Also protect recordings and documents directories
        for subdir in ["recordings", "documents", "resumes", "Backups"] {
            let subdirURL = dir.appendingPathComponent(subdir)
            if fm.fileExists(atPath: subdirURL.path) {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: subdirURL.path)
            }
        }
    }

    static func databaseURL() throws -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = appSupport.appendingPathComponent("Landit", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("landit.sqlite")
    }

    /// `~/Library/Application Support/Landit/Backups/`, created 0700.
    static func backupsDirectoryURL() throws -> URL {
        let directory = try databaseURL().deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return directory
    }

    // MARK: - Integrity

    /// Runs `PRAGMA quick_check` against the live database. Returns the raw
    /// rows; a healthy database returns `["ok"]`.
    nonisolated func quickCheck() throws -> [String] {
        try dbWriter.read { try Self.quickCheckRows($0) }
    }

    static func quickCheckRows(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "PRAGMA quick_check")
    }

    static func integrityCheckRows(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "PRAGMA integrity_check")
    }

    /// Full `PRAGMA integrity_check` (slow on large databases; use on copies).
    static func integrityCheck(_ reader: any DatabaseReader) throws -> [String] {
        try reader.read { try integrityCheckRows($0) }
    }

    // MARK: - Migrations

    /// Debug builds erase the database when a migration definition changes;
    /// release builds never do.
    #if DEBUG
    static let debugEraseDefault = true
    #else
    static let debugEraseDefault = false
    #endif

    /// The app's migrator. Backup staging and test fixtures pass
    /// `eraseDatabaseOnSchemaChange: false` so a user's data is never wiped.
    static func makeMigrator(eraseDatabaseOnSchemaChange: Bool = AppDatabase.debugEraseDefault) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.eraseDatabaseOnSchemaChange = eraseDatabaseOnSchemaChange

        migrator.registerMigration("v1_create_tables") { db in
            // Applications
            try db.create(table: "applications") { t in
                t.primaryKey("id", .text)
                t.column("title", .text).notNull()
                t.column("company", .text).notNull()
                t.column("platform", .text).notNull()
                t.column("url", .text)
                t.column("applyUrl", .text)
                t.column("location", .text)
                t.column("description", .text).defaults(to: "")
                t.column("department", .text).defaults(to: "")

                // Scoring
                t.column("matchScore", .integer)
                t.column("reasoning", .text)
                t.column("coverLetter", .text)
                t.column("skillOverlap", .text).defaults(to: "[]")
                t.column("missingSkills", .text).defaults(to: "[]")
                t.column("redFlags", .text).defaults(to: "[]")
                t.column("improveMatch", .text).defaults(to: "")

                // Status
                t.column("status", .text).notNull().defaults(to: "discovered")
                t.column("appliedAt", .text)
                t.column("discoveredAt", .text).notNull().defaults(sql: "(datetime('now'))")
                t.column("lastActivity", .text)

                // Follow-ups
                t.column("followUpDate", .text)
                t.column("followUpCount", .integer).defaults(to: 0)

                // Enrichment
                t.column("salaryMin", .integer)
                t.column("salaryMax", .integer)
                t.column("datePosted", .text)
                t.column("source", .text).defaults(to: "")
                t.column("notes", .text).defaults(to: "")
                t.column("tags", .text).defaults(to: "")
                t.column("tailoredResume", .text).defaults(to: "")
                t.column("metadata", .text).defaults(to: "{}")
            }
            try db.create(index: "idx_applications_status", on: "applications", columns: ["status"])
            try db.create(index: "idx_applications_company", on: "applications", columns: ["company"])
            try db.create(index: "idx_applications_score", on: "applications", columns: ["matchScore"])
            try db.create(index: "idx_applications_discovered", on: "applications", columns: ["discoveredAt"])

            // Ignored hashes
            try db.create(table: "ignoredHashes") { t in
                t.primaryKey("hash", .text)
                t.column("title", .text)
                t.column("company", .text)
                t.column("ignoredAt", .text).defaults(sql: "(datetime('now'))")
            }

            // Interview sessions
            try db.create(table: "interviewSessions") { t in
                t.primaryKey("id", .text)
                t.column("date", .text).notNull()
                t.column("durationSeconds", .integer).notNull()
                t.column("interviewType", .text).notNull()
                t.column("difficulty", .text).notNull()
                t.column("language", .text).notNull().defaults(to: "English")
                t.column("overallScore", .integer).notNull()
                t.column("categoryScores", .text).notNull()
                t.column("strengths", .text).notNull().defaults(to: "[]")
                t.column("weaknesses", .text).notNull().defaults(to: "[]")
                t.column("suggestedAnswers", .text).defaults(to: "[]")
                t.column("summary", .text).notNull()
                t.column("transcript", .text).defaults(to: "[]")
                t.column("recordingPath", .text)
                t.column("jobDescription", .text).defaults(to: "")
                t.column("resumeContext", .text).defaults(to: "")
                t.column("templateId", .text)
                t.column("applicationId", .text).references("applications", onDelete: .setNull)
                t.column("aiProvider", .text).notNull()
                t.column("aiModel", .text).notNull()
                t.column("mode", .text)
            }
            try db.create(index: "idx_sessions_date", on: "interviewSessions", columns: ["date"])
            try db.create(index: "idx_sessions_type", on: "interviewSessions", columns: ["interviewType"])
            try db.create(index: "idx_sessions_application", on: "interviewSessions", columns: ["applicationId"])

            // Contacts
            try db.create(table: "contacts") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("company", .text)
                t.column("role", .text)
                t.column("linkedinUrl", .text)
                t.column("email", .text)
                t.column("phone", .text)
                t.column("connectionStatus", .text).defaults(to: "none")
                t.column("notes", .text).defaults(to: "")
                t.column("lastContacted", .text)
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
                t.column("referredBy", .text).references("contacts", onDelete: .setNull)
                t.column("referralStatus", .text).defaults(to: "none")
            }
            try db.create(index: "idx_contacts_company", on: "contacts", columns: ["company"])

            // Offers
            try db.create(table: "offers") { t in
                t.primaryKey("id", .text)
                // Offers may be entered before a pipeline application exists.
                t.column("applicationId", .text).references("applications", onDelete: .setNull)
                t.column("company", .text)
                t.column("baseSalary", .integer)
                t.column("equityValue", .integer)
                t.column("equityVestingYears", .integer).defaults(to: 4)
                t.column("signingBonus", .integer)
                t.column("annualBonusPct", .double)
                t.column("remotePolicy", .text)
                t.column("ptoDays", .integer)
                t.column("benefitsNotes", .text).defaults(to: "")
                t.column("offerDate", .text)
                t.column("deadline", .text)
                t.column("status", .text).defaults(to: "pending")
                t.column("notes", .text).defaults(to: "")
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
            }

            // User profile (singleton)
            try db.create(table: "userProfile") { t in
                t.primaryKey("id", .integer).check { $0 == 1 }
                t.column("firstName", .text).notNull().defaults(to: "")
                t.column("lastName", .text).notNull().defaults(to: "")
                t.column("email", .text).notNull().defaults(to: "")
                t.column("phone", .text).defaults(to: "")
                t.column("location", .text).defaults(to: "")
                t.column("linkedinUrl", .text).defaults(to: "")
                t.column("githubUrl", .text).defaults(to: "")
                t.column("portfolioUrl", .text).defaults(to: "")
                t.column("currentRole", .text).defaults(to: "")
                t.column("experienceYears", .integer).defaults(to: 0)
                t.column("targetRoles", .text).defaults(to: "[]")
                t.column("skillsPrimary", .text).defaults(to: "[]")
                t.column("skillsSecondary", .text).defaults(to: "[]")
                t.column("idealJobDescription", .text).defaults(to: "")
                t.column("resumePath", .text).defaults(to: "")
                t.column("resumeText", .text).defaults(to: "")
                t.column("minMatchScore", .integer).defaults(to: 65)
                t.column("remoteOnly", .boolean).defaults(to: false)
                t.column("preferredLocations", .text).defaults(to: "[]")
                t.column("excludedCompanies", .text).defaults(to: "[]")
                t.column("favoriteCompanies", .text).defaults(to: "[]")
                t.column("commonAnswers", .text).defaults(to: "{}")
                t.column("greenhouseSlugs", .text).defaults(to: "[]")
                t.column("leverSlugs", .text).defaults(to: "[]")
                t.column("customCareerPages", .text).defaults(to: "[]")
                t.column("searchQueries", .text).defaults(to: "[]")
                t.column("searchLocations", .text).defaults(to: "[]")
                t.column("searchDistanceMiles", .integer).defaults(to: 50)
                t.column("searchResultsPerQuery", .integer).defaults(to: 25)
                t.column("searchSalaryMin", .integer).defaults(to: 0)
                t.column("discoverIntervalHours", .integer).defaults(to: 6)
                t.column("scoreIntervalMinutes", .integer).defaults(to: 30)
                t.column("scheduleEnabled", .boolean).defaults(to: true)
                t.column("maxApplicationsPerDay", .integer).defaults(to: 25)
                t.column("minDelaySeconds", .integer).defaults(to: 60)
                t.column("maxDelaySeconds", .integer).defaults(to: 180)
                t.column("workAuthorization", .text).defaults(to: "us_citizen")
                t.column("updatedAt", .text).defaults(sql: "(datetime('now'))")
            }

            // Anonymous signals
            try db.create(table: "anonymousSignals") { t in
                t.primaryKey("id", .text)
                t.column("timestamp", .text).notNull()
                t.column("company", .text).notNull().defaults(to: "unknown")
                t.column("role", .text).notNull().defaults(to: "general")
                t.column("interviewType", .text).notNull()
                t.column("difficulty", .text).notNull()
                t.column("overallScore", .integer).notNull()
                t.column("categoryScores", .text).notNull().defaults(to: "[]")
                t.column("durationSeconds", .integer).notNull().defaults(to: 0)
                t.column("resumeMatchScore", .integer)
                t.column("missingSkillCount", .integer)
            }
            try db.create(index: "idx_signals_company", on: "anonymousSignals", columns: ["company"])
            try db.create(index: "idx_signals_type", on: "anonymousSignals", columns: ["interviewType"])

            // Streaks
            try db.create(table: "streakData") { t in
                t.primaryKey("id", .integer).check { $0 == 1 }
                t.column("currentStreak", .integer).defaults(to: 0)
                t.column("longestStreak", .integer).defaults(to: 0)
                t.column("lastPracticeDate", .text)
                t.column("totalSessions", .integer).defaults(to: 0)
                t.column("practiceHistory", .text).defaults(to: "[]")
            }

            // Interview countdowns
            try db.create(table: "interviewCountdowns") { t in
                t.primaryKey("id", .text)
                t.column("company", .text).notNull()
                t.column("role", .text).notNull()
                t.column("interviewDate", .text).notNull()
                t.column("notificationsEnabled", .boolean).defaults(to: true)
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
            }

            // AI providers
            try db.create(table: "aiProviders") { t in
                t.primaryKey("providerId", .text)
                t.column("displayName", .text).notNull()
                t.column("isConfigured", .boolean).defaults(to: false)
                t.column("defaultModel", .text)
                t.column("updatedAt", .text).defaults(sql: "(datetime('now'))")
            }

            // AI feature routing
            try db.create(table: "aiFeatureRouting") { t in
                t.primaryKey("feature", .text)
                t.column("providerId", .text).notNull().references("aiProviders")
                t.column("modelOverride", .text)
            }

            // Interview templates
            try db.create(table: "interviewTemplates") { t in
                t.primaryKey("id", .text)
                t.column("company", .text).notNull()
                t.column("role", .text).notNull()
                t.column("interviewType", .text).notNull()
                t.column("difficulty", .text).notNull()
                t.column("language", .text).defaults(to: "English")
                t.column("jobDescription", .text).defaults(to: "")
                t.column("isBuiltin", .boolean).defaults(to: false)
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
            }

            // Prep notes
            try db.create(table: "prepNotes") { t in
                t.primaryKey("id", .text)
                t.column("applicationId", .text).notNull().references("applications", onDelete: .cascade)
                t.column("noteType", .text).notNull()
                t.column("content", .text).notNull()
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
                t.column("updatedAt", .text).defaults(sql: "(datetime('now'))")
            }
            try db.create(index: "idx_prep_notes_app", on: "prepNotes", columns: ["applicationId"])

            // Documents
            try db.create(table: "documents") { t in
                t.primaryKey("id", .text)
                t.column("applicationId", .text).notNull().references("applications", onDelete: .cascade)
                t.column("docType", .text).notNull()
                t.column("filePath", .text).notNull()
                t.column("fileName", .text).notNull()
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
            }

            // Seed default AI providers
            try db.execute(sql: """
                INSERT INTO aiProviders (providerId, displayName) VALUES
                ('gemini', 'Google Gemini'),
                ('openai', 'OpenAI'),
                ('anthropic', 'Anthropic'),
                ('groq', 'Groq')
                """)

            // Seed default feature routing
            try db.execute(sql: """
                INSERT INTO aiFeatureRouting (feature, providerId) VALUES
                ('scoring', 'anthropic'),
                ('cover_letter', 'anthropic'),
                ('resume_tailoring', 'anthropic'),
                ('form_analysis', 'anthropic'),
                ('interviewer', 'gemini'),
                ('coach', 'gemini'),
                ('analyzer', 'gemini'),
                ('profile_analysis', 'anthropic')
                """)

            // Seed singleton rows
            try db.execute(sql: "INSERT INTO userProfile (id) VALUES (1)")
            try db.execute(sql: "INSERT INTO streakData (id) VALUES (1)")
        }

        migrator.registerMigration("v2_add_cloud_columns") { db in
            try db.alter(table: "userProfile") { t in
                t.add(column: "cloudUserId", .text).defaults(to: "")
                t.add(column: "lastSyncAt", .text).defaults(to: "")
            }
        }

        migrator.registerMigration("v3_add_sync_columns") { db in
            try db.alter(table: "applications") { t in
                t.add(column: "updatedAt", .text).defaults(to: "")
            }
            try db.alter(table: "contacts") { t in
                t.add(column: "updatedAt", .text).defaults(to: "")
            }
            try db.alter(table: "offers") { t in
                t.add(column: "updatedAt", .text).defaults(to: "")
            }
            try db.alter(table: "interviewSessions") { t in
                t.add(column: "updatedAt", .text).defaults(to: "")
            }
            try db.alter(table: "interviewCountdowns") { t in
                t.add(column: "updatedAt", .text).defaults(to: "")
            }
            // Backfill existing rows with current timestamp
            let now = CachedFormatters.iso8601.string(from: Date())
            for table in ["applications", "contacts", "offers", "interviewSessions", "interviewCountdowns"] {
                try db.execute(sql: "UPDATE \(table) SET updatedAt = ? WHERE updatedAt = ''", arguments: [now])
            }
        }

        // Fix documents table: remove NOT NULL + foreign key on applicationId
        // so standalone document imports (no linked application) work.
        migrator.registerMigration("v4_fix_documents_nullable_appid") { db in
            try db.rename(table: "documents", to: "documents_old")
            try db.create(table: "documents") { t in
                t.primaryKey("id", .text)
                t.column("applicationId", .text).defaults(to: "")
                t.column("docType", .text).notNull()
                t.column("filePath", .text).notNull()
                t.column("fileName", .text).notNull()
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
            }
            try db.execute(sql: """
                INSERT INTO documents (id, applicationId, docType, filePath, fileName, createdAt)
                SELECT id, applicationId, docType, filePath, fileName, createdAt FROM documents_old
                """)
            try db.drop(table: "documents_old")
        }

        // Salary cache table for offline access and instant loading
        migrator.registerMigration("v5_salary_cache") { db in
            try db.create(table: "salaryCache") { t in
                t.primaryKey("id", .text) // role name as key
                t.column("role", .text).notNull()
                t.column("blsLabel", .text).defaults(to: "")
                t.column("blsMean", .integer)
                t.column("blsP25", .integer)
                t.column("blsMedian", .integer)
                t.column("blsP75", .integer)
                t.column("blsP90", .integer)
                t.column("blsYear", .text)
                t.column("h1bCount", .integer)
                t.column("h1bAverage", .integer)
                t.column("h1bMedian", .integer)
                t.column("h1bP25", .integer)
                t.column("h1bP75", .integer)
                t.column("h1bMin", .integer)
                t.column("h1bMax", .integer)
                t.column("h1bYear", .text)
                t.column("fetchedAt", .text).notNull()
            }
        }

        // Contact thumbnail URL (profile photo cache)
        migrator.registerMigration("v6_contact_thumbnail") { db in
            try db.alter(table: "contacts") { t in
                t.add(column: "thumbnailUrl", .text).defaults(to: "")
            }
        }

        // Drop the NOT NULL + FK constraint on prepNotes.applicationId so
        // standalone notes (not tied to an application) can be created.
        // Mirrors v4 documents fix.
        migrator.registerMigration("v7_fix_prepnotes_nullable_appid") { db in
            try db.rename(table: "prepNotes", to: "prepNotes_old")
            try db.create(table: "prepNotes") { t in
                t.primaryKey("id", .text)
                t.column("applicationId", .text).defaults(to: "")
                t.column("noteType", .text).notNull()
                t.column("content", .text).notNull()
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
                t.column("updatedAt", .text).defaults(sql: "(datetime('now'))")
            }
            try db.execute(sql: """
                INSERT INTO prepNotes (id, applicationId, noteType, content, createdAt, updatedAt)
                SELECT id, applicationId, noteType, content, createdAt, updatedAt FROM prepNotes_old
                """)
            try db.drop(table: "prepNotes_old")
            try db.create(index: "idx_prep_notes_app", on: "prepNotes", columns: ["applicationId"])
        }

        // Follow-up attempts log — tracks every drafted/sent follow-up email.
        // No FK on applicationId (soft link) so orphaned attempts don't crash
        // or vanish if an application is deleted.
        migrator.registerMigration("v8_follow_up_attempts") { db in
            try db.create(table: "followUpAttempts") { t in
                t.primaryKey("id", .text)
                t.column("applicationId", .text).notNull().defaults(to: "")
                t.column("company", .text).notNull().defaults(to: "")
                t.column("role", .text).notNull().defaults(to: "")
                t.column("tone", .text).notNull().defaults(to: "polite")
                t.column("subject", .text).notNull().defaults(to: "")
                t.column("body", .text).notNull().defaults(to: "")
                t.column("recipientEmail", .text).defaults(to: "")
                t.column("status", .text).notNull().defaults(to: "drafted") // drafted | opened | sent | discarded
                t.column("draftedAt", .text).notNull().defaults(sql: "(datetime('now'))")
                t.column("openedAt", .text)
                t.column("confirmedSentAt", .text)
                t.column("userConfirmed", .boolean).notNull().defaults(to: false)
                t.column("aiProvider", .text).defaults(to: "")
                t.column("aiModel", .text).defaults(to: "")
            }
            try db.create(index: "idx_followup_attempts_app", on: "followUpAttempts", columns: ["applicationId"])
            try db.create(index: "idx_followup_attempts_status", on: "followUpAttempts", columns: ["status"])
        }

        migrator.registerMigration("v9_session_recordings") { db in
            try db.create(table: "sessionRecordings", ifNotExists: true) { t in
                t.primaryKey("id", .text)
                t.column("sessionId", .text).notNull()
                t.column("audioPath", .text).notNull().defaults(to: "")
                t.column("duration", .real).notNull().defaults(to: 0)
                t.column("fileSize", .integer).notNull().defaults(to: 0)
                t.column("transcriptJSON", .text).notNull().defaults(to: "[]")
                t.column("analysisJSON", .text).notNull().defaults(to: "{}")
                t.column("labels", .text).notNull().defaults(to: "")
                t.column("status", .text).notNull().defaults(to: "recording")
                t.column("createdAt", .text).notNull().defaults(to: "")
                t.column("updatedAt", .text).notNull().defaults(to: "")
            }
            try db.create(index: "idx_recordings_session", on: "sessionRecordings", columns: ["sessionId"], ifNotExists: true)
        }

        migrator.registerMigration("v10_video_recordings") { db in
            try db.create(table: "videoRecordings", ifNotExists: true) { t in
                t.primaryKey("id", .text)
                t.column("title", .text).notNull().defaults(to: "")
                t.column("mode", .text).notNull().defaults(to: "cameraOnly")
                t.column("filePath", .text).notNull().defaults(to: "")
                t.column("thumbnailPath", .text).notNull().defaults(to: "")
                t.column("duration", .real).notNull().defaults(to: 0)
                t.column("fileSize", .integer).notNull().defaults(to: 0)
                t.column("transcriptJSON", .text).notNull().defaults(to: "[]")
                t.column("analysisJSON", .text).notNull().defaults(to: "{}")
                t.column("tags", .text).notNull().defaults(to: "")
                t.column("applicationId", .text)
                    .references("applications", onDelete: .setNull)
                t.column("status", .text).notNull().defaults(to: "recording")
                t.column("createdAt", .text).notNull().defaults(to: "")
                t.column("updatedAt", .text).notNull().defaults(to: "")
            }
            try db.create(index: "idx_video_recordings_status", on: "videoRecordings", columns: ["status"])
            try db.create(index: "idx_video_recordings_app", on: "videoRecordings", columns: ["applicationId"])
            try db.create(index: "idx_video_recordings_created", on: "videoRecordings", columns: ["createdAt"])
        }
        // Persist AI analysis results so they survive navigation and enable
        // version-over-version comparison (V1 score → V2 score).
        migrator.registerMigration("v11_analysis_results") { db in
            try db.create(table: "analysisResults") { t in
                t.primaryKey("id", .text)
                t.column("analysisType", .text).notNull()        // resume, resumeFit, contract, linkedin, coverLetterScore
                t.column("documentId", .text).notNull().defaults(to: "")  // resume id, contract filename, etc.
                t.column("resultJSON", .text).notNull()           // full Codable result as JSON
                t.column("score", .integer)                       // top-level score for quick display
                t.column("aiProvider", .text).notNull().defaults(to: "")
                t.column("aiModel", .text).notNull().defaults(to: "")
                t.column("version", .integer).notNull().defaults(to: 1)  // auto-incremented per type+doc
                t.column("createdAt", .text).notNull().defaults(sql: "(datetime('now'))")
            }
            try db.create(index: "idx_analysis_type_doc", on: "analysisResults", columns: ["analysisType", "documentId"])
            try db.create(index: "idx_analysis_created", on: "analysisResults", columns: ["createdAt"])
        }

        // A live interview produces at most one transcription record. Older
        // builds could create duplicates after a retry, so keep the newest
        // row for each non-empty session before enforcing the invariant.
        migrator.registerMigration("v12_unique_session_recording") { db in
            try db.execute(sql: """
                DELETE FROM sessionRecordings
                WHERE sessionId <> ''
                  AND EXISTS (
                    SELECT 1
                    FROM sessionRecordings AS newer
                    WHERE newer.sessionId = sessionRecordings.sessionId
                      AND (
                        newer.createdAt > sessionRecordings.createdAt
                        OR (
                            newer.createdAt = sessionRecordings.createdAt
                            AND newer.id > sessionRecordings.id
                        )
                      )
                  )
                """)
            try db.execute(sql: """
                CREATE UNIQUE INDEX IF NOT EXISTS idx_recordings_session_unique
                ON sessionRecordings(sessionId)
                WHERE sessionId <> ''
                """)
        }

        // Offers are useful as standalone records. Older releases required a
        // non-empty applicationId, while the UI intentionally created offers
        // with "". Rebuild the table so existing rows survive, empty IDs are
        // normalized to NULL, and imported/manual offers can carry a company.
        migrator.registerMigration("v13_standalone_offers") { db in
            try db.rename(table: "offers", to: "offers_old")
            try db.create(table: "offers") { t in
                t.primaryKey("id", .text)
                t.column("applicationId", .text).references("applications", onDelete: .setNull)
                t.column("company", .text)
                t.column("baseSalary", .integer)
                t.column("equityValue", .integer)
                t.column("equityVestingYears", .integer).defaults(to: 4)
                t.column("signingBonus", .integer)
                t.column("annualBonusPct", .double)
                t.column("remotePolicy", .text)
                t.column("ptoDays", .integer)
                t.column("benefitsNotes", .text).defaults(to: "")
                t.column("offerDate", .text)
                t.column("deadline", .text)
                t.column("status", .text).defaults(to: "pending")
                t.column("notes", .text).defaults(to: "")
                t.column("createdAt", .text).defaults(sql: "(datetime('now'))")
                t.column("updatedAt", .text).defaults(to: "")
            }
            try db.execute(sql: """
                INSERT INTO offers (
                    id, applicationId, company, baseSalary, equityValue,
                    equityVestingYears, signingBonus, annualBonusPct,
                    remotePolicy, ptoDays, benefitsNotes, offerDate, deadline,
                    status, notes, createdAt, updatedAt
                )
                SELECT
                    id, NULLIF(applicationId, ''), NULL, baseSalary, equityValue,
                    equityVestingYears, signingBonus, annualBonusPct,
                    remotePolicy, ptoDays, benefitsNotes, offerDate, deadline,
                    status, notes, createdAt, updatedAt
                FROM offers_old
                """)
            try db.drop(table: "offers_old")
        }

        // Supervised application execution ledger. Packets and executions are
        // soft-linked to applications so deleting an application never causes
        // an audit record to disappear unexpectedly.
        migrator.registerMigration("v14_application_execution_ledger") { db in
            try db.create(table: "applicationPackets") { t in
                t.primaryKey("id", .text)
                t.column("applicationId", .text).notNull().defaults(to: "")
                t.column("version", .integer).notNull().defaults(to: 1)
                t.column("status", .text).notNull().defaults(to: "ready")
                t.column("answersJSON", .text).notNull().defaults(to: "{}")
                t.column("resumePath", .text)
                t.column("coverLetterPath", .text)
                t.column("createdAt", .text).notNull().defaults(sql: "(datetime('now'))")
                t.column("reviewedAt", .text)
                t.column("approvedAt", .text)
            }
            try db.execute(sql: """
                CREATE UNIQUE INDEX idx_application_packets_app_version
                ON applicationPackets(applicationId, version)
                """)

            try db.create(table: "applicationExecutionAttempts") { t in
                t.primaryKey("id", .text)
                t.column("applicationId", .text).notNull().defaults(to: "")
                t.column("packetId", .text).notNull().defaults(to: "")
                t.column("mode", .text).notNull().defaults(to: "assist_webview")
                t.column("ats", .text).notNull().defaults(to: "unknown")
                t.column("sourceURL", .text).notNull().defaults(to: "")
                t.column("status", .text).notNull().defaults(to: "started")
                t.column("startedAt", .text).notNull().defaults(sql: "(datetime('now'))")
                t.column("finishedAt", .text)
                t.column("filledCount", .integer).notNull().defaults(to: 0)
                t.column("filledFieldsJSON", .text).notNull().defaults(to: "[]")
                t.column("skippedFieldsJSON", .text).notNull().defaults(to: "[]")
                t.column("observedURL", .text)
                t.column("errorMessage", .text)
                t.column("userApproved", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "idx_application_executions_app", on: "applicationExecutionAttempts", columns: ["applicationId", "startedAt"])
            try db.create(index: "idx_application_executions_status", on: "applicationExecutionAttempts", columns: ["status"])

            try db.create(table: "applicationFieldAudit") { t in
                t.primaryKey("id", .text)
                t.column("entityType", .text).notNull()
                t.column("entityId", .text).notNull()
                t.column("applicationId", .text)
                t.column("fieldName", .text).notNull()
                t.column("operation", .text).notNull()
                t.column("oldValueJSON", .text)
                t.column("newValueJSON", .text)
                t.column("valuePolicy", .text).notNull().defaults(to: "clear")
                t.column("oldValueHash", .text)
                t.column("newValueHash", .text)
                t.column("actor", .text).notNull().defaults(to: "user")
                t.column("source", .text).notNull().defaults(to: "")
                t.column("correlationId", .text)
                t.column("changedAt", .text).notNull().defaults(sql: "(datetime('now'))")
            }
            try db.create(index: "idx_application_audit_entity", on: "applicationFieldAudit", columns: ["entityType", "entityId", "changedAt"])
            try db.create(index: "idx_application_audit_app", on: "applicationFieldAudit", columns: ["applicationId", "changedAt"])

            try db.create(table: "jobFreshness") { t in
                t.primaryKey("applicationId", .text)
                    .references("applications", onDelete: .cascade)
                t.column("canonicalKey", .text).notNull().defaults(to: "")
                t.column("source", .text).notNull().defaults(to: "")
                t.column("firstSeenAt", .text).notNull()
                t.column("lastSeenAt", .text)
                t.column("lastCheckedAt", .text)
                t.column("lastSuccessfulFetchAt", .text)
                t.column("sourceUpdatedAt", .text)
                t.column("expiresAt", .text)
                t.column("nextCheckAt", .text)
                t.column("freshnessStatus", .text).notNull().defaults(to: "unknown")
                t.column("contentHash", .text)
                t.column("consecutiveFailures", .integer).notNull().defaults(to: 0)
                t.column("lastError", .text)
                t.column("updatedAt", .text).notNull()
            }
            try db.create(index: "idx_job_freshness_status", on: "jobFreshness", columns: ["freshnessStatus", "nextCheckAt"])

            // Preserve a conservative freshness record for jobs already in
            // the database. We do not claim they are fresh without a fetch;
            // the agent can promote these rows after a successful refresh.
            try db.execute(sql: """
                INSERT INTO jobFreshness (
                    applicationId, canonicalKey, source, firstSeenAt,
                    lastSeenAt, freshnessStatus, updatedAt
                )
                SELECT id, id, COALESCE(source, ''), discoveredAt,
                       discoveredAt, 'unknown', discoveredAt
                FROM applications
                WHERE id NOT IN (SELECT applicationId FROM jobFreshness)
                """)
        }

        // v15: sample-data marker (KIN-18). Rows written by SampleDataSeeder
        // carry isSample = 1; every other row (including all existing rows) is
        // real. The flag is deliberately not part of the Codable models, so
        // exports keep their shape and GRDB updates never touch it.
        //
        // WARNING for future migrations: any table rebuild (CREATE new /
        // INSERT ... SELECT <column list> / DROP old, as in v4, v7, v13) of
        // applications, contacts, offers, interviewSessions or prepNotes MUST
        // carry `isSample` in the column list. Omitting it silently turns every
        // sample row into a real row (NOT NULL DEFAULT 0), which leaks
        // fictional data into exports and AI context. Guarded by
        // MigrationFixtureTests.isSampleSurvivesMigrationChain.
        migrator.registerMigration("v15_sample_data_marker") { db in
            for table in ["applications", "contacts", "offers", "interviewSessions", "prepNotes"] {
                try db.alter(table: table) { t in
                    t.add(column: "isSample", .boolean).notNull().defaults(to: false)
                }
            }
            // Partial index: serves removal and sampleRowCount (isSample = 1)
            // only. SQLite cannot use it for the isSample = 0 read predicates.
            try db.create(
                index: "idx_applications_is_sample",
                on: "applications",
                columns: ["isSample"],
                condition: Column("isSample") == true
            )
        }

        return migrator
    }
}
