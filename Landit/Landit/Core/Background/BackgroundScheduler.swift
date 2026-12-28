import Foundation
import os

private actor BackgroundRunGate {
    private var active = false

    func acquire() -> Bool {
        guard !active else { return false }
        active = true
        return true
    }

    func release() {
        active = false
    }
}

@MainActor @Observable
final class BackgroundScheduler {
    static let shared = BackgroundScheduler()
    private let logger = Logger(subsystem: "com.landit.app", category: "Scheduler")

    var isDiscoveryRunning = false
    var isScoringRunning = false
    var lastDiscoveryRun: Date?
    var lastScoringRun: Date?
    var lastFollowUpCheck: Date?
    var lastGhostCheck: Date?

    private var discoveryTask: Task<Void, Never>?
    private var scoringTask: Task<Void, Never>?
    private var followUpTask: Task<Void, Never>?
    private var ghostTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var backupTask: Task<Void, Never>?
    private let discoveryGate = BackgroundRunGate()
    private let scoringGate = BackgroundRunGate()
    private let followUpGate = BackgroundRunGate()
    private let ghostGate = BackgroundRunGate()
    private let countdownGate = BackgroundRunGate()

    // MARK: - Start / Stop

    private var isRunning = false
    private var runGeneration = UUID()

    func startAll() {
        // Before the guard on purpose: every startAll() re-syncs the weekly review
        // request (idempotent, fixed identifier). This also runs on restore restarts;
        // that is safe because it touches only UNUserNotificationCenter and
        // UserDefaults, never the database.
        Task {
            await NotificationManager.shared.checkStatus()
            NotificationManager.shared.syncWeeklyReviewSchedule()
        }
        guard !isRunning else { return }
        isRunning = true
        runGeneration = UUID()
        let generation = runGeneration
        logger.info("Starting background scheduler")
        startDiscoveryLoop(generation: generation)
        startScoringLoop(generation: generation)
        startFollowUpLoop(generation: generation)
        startGhostDetectionLoop(generation: generation)
        startCountdownLoop(generation: generation)
        startBackupLoop(generation: generation)
    }

    func stopAll() {
        isRunning = false
        // Invalidate the generation before cancelling. A detached task may
        // already be inside a database/network call and cancellation is
        // cooperative; the generation check prevents stale completions from
        // publishing state or scheduling notifications after a restart.
        runGeneration = UUID()
        logger.info("Stopping background scheduler")
        discoveryTask?.cancel()
        scoringTask?.cancel()
        followUpTask?.cancel()
        ghostTask?.cancel()
        countdownTask?.cancel()
        backupTask?.cancel()
        discoveryTask = nil
        scoringTask = nil
        followUpTask = nil
        ghostTask = nil
        countdownTask = nil
        backupTask = nil
        isDiscoveryRunning = false
        isScoringRunning = false
    }

    fileprivate func isGenerationActive(_ generation: UUID) -> Bool {
        isRunning && runGeneration == generation
    }

    // MARK: - Discovery Loop

    private func startDiscoveryLoop(generation: UUID) {
        discoveryTask?.cancel()
        discoveryTask = Task.detached { [generation] in
            // Initial delay — let the app settle
            try? await Task.sleep(for: .seconds(30))

            while !Task.isCancelled {
                guard await BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                let db = AppDatabase.shared
                let profileStore = ProfileStore(database: db)
                let profile: UserProfile?
                do {
                    profile = try await profileStore.fetch()
                } catch {
                    Logger(subsystem: "com.landit.app", category: "Scheduler")
                        .error("Scheduled discovery profile read failed: \(error.localizedDescription)")
                    profile = nil
                }
                guard let profile, AutomationConsent.discoveryAllowed() else {
                    try? await Task.sleep(for: .seconds(300))
                    continue
                }

                let intervalHours = max(1, profile.discoverIntervalHours)

                // Check if enough time has passed
                let lastRun = await BackgroundScheduler.shared.lastDiscoveryRun
                if let last = lastRun,
                   Date().timeIntervalSince(last) < Double(intervalHours * 3600) {
                    try? await Task.sleep(for: .seconds(300))
                    continue
                }

                // Heavy work — runs off main thread
                guard await BackgroundScheduler.shared.isGenerationActive(generation),
                      await BackgroundScheduler.shared.discoveryGate.acquire()
                else { return }
                guard await BackgroundScheduler.shared.isGenerationActive(generation) else {
                    await BackgroundScheduler.shared.discoveryGate.release()
                    return
                }
                await MainActor.run {
                    guard BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                    BackgroundScheduler.shared.isDiscoveryRunning = true
                }
                let result = await DiscoveryRunner.run(profile: profile)
                await BackgroundScheduler.shared.discoveryGate.release()
                await MainActor.run {
                    guard BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                    BackgroundScheduler.shared.isDiscoveryRunning = false
                    BackgroundScheduler.shared.lastDiscoveryRun = Date()
                    if !result.failedSources.isEmpty {
                        let failures = result.failedSources.compactMap(\.errorMessage).joined(separator: "; ")
                        Logger(subsystem: "com.landit.app", category: "Scheduler")
                            .error("Scheduled discovery completed with \(result.failedSources.count) failed source(s): \(failures)")
                    }
                    NotificationManager.shared.notifyDiscoveryComplete(newJobs: result.new, scoredAboveThreshold: 0)
                }

                try? await Task.sleep(for: .seconds(intervalHours * 3600))
            }
        }
    }

    // MARK: - Scoring Loop

    private func startScoringLoop(generation: UUID) {
        scoringTask?.cancel()
        scoringTask = Task.detached { [generation] in
            // Initial delay
            try? await Task.sleep(for: .seconds(60))

            while !Task.isCancelled {
                guard await BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                let db = AppDatabase.shared
                let profileStore = ProfileStore(database: db)
                let profile: UserProfile?
                do {
                    profile = try await profileStore.fetch()
                } catch {
                    Logger(subsystem: "com.landit.app", category: "Scheduler")
                        .error("Scheduled scoring profile read failed: \(error.localizedDescription)")
                    profile = nil
                }
                guard let profile, let provider = AutomationConsent.scoringProvider() else {
                    try? await Task.sleep(for: .seconds(300))
                    continue
                }

                let intervalMinutes = max(5, profile.scoreIntervalMinutes)

                let lastRun = await BackgroundScheduler.shared.lastScoringRun
                if let last = lastRun,
                   Date().timeIntervalSince(last) < Double(intervalMinutes * 60) {
                    try? await Task.sleep(for: .seconds(120))
                    continue
                }

                // Heavy work — runs off main thread
                guard await BackgroundScheduler.shared.isGenerationActive(generation),
                      await BackgroundScheduler.shared.scoringGate.acquire()
                else { return }
                guard await BackgroundScheduler.shared.isGenerationActive(generation) else {
                    await BackgroundScheduler.shared.scoringGate.release()
                    return
                }
                await MainActor.run { BackgroundScheduler.shared.isScoringRunning = true }
                let result = await ScoringRunner.run(profile: profile, provider: provider)
                await BackgroundScheduler.shared.scoringGate.release()
                await MainActor.run {
                    guard BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                    BackgroundScheduler.shared.isScoringRunning = false
                    BackgroundScheduler.shared.lastScoringRun = Date()
                    NotificationManager.shared.notifyScoringComplete(count: result.scored, aboveThreshold: result.aboveThreshold)
                }

                try? await Task.sleep(for: .seconds(intervalMinutes * 60))
            }
        }
    }

    // MARK: - Follow-Up Check Loop

    private func startFollowUpLoop(generation: UUID) {
        followUpTask?.cancel()
        followUpTask = Task.detached { [generation] in
            try? await Task.sleep(for: .seconds(45))

            while !Task.isCancelled {
                guard await BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                let db = AppDatabase.shared
                let appStore = ApplicationStore(database: db)
                let manager = FollowUpManager(store: appStore)

                do {
                    guard await BackgroundScheduler.shared.followUpGate.acquire() else {
                        try? await Task.sleep(for: .seconds(60))
                        continue
                    }
                    guard await BackgroundScheduler.shared.isGenerationActive(generation) else {
                        await BackgroundScheduler.shared.followUpGate.release()
                        return
                    }
                    // Notifications never mention sample companies (KIN-18).
                    let overdue = try await manager.getOverdue(includeSample: false)
                    await BackgroundScheduler.shared.followUpGate.release()
                    let items = Array(overdue.prefix(5))
                    await MainActor.run {
                        guard BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                        for app in items {
                            NotificationManager.shared.scheduleFollowUpReminder(
                                applicationId: app.id,
                                company: app.company,
                                role: app.title,
                                date: Date()
                            )
                        }
                    }
                } catch {
                    await BackgroundScheduler.shared.followUpGate.release()
                    Logger(subsystem: "com.landit.app", category: "Scheduler")
                        .error("Scheduled follow-up check failed: \(error.localizedDescription)")
                }

                await MainActor.run {
                    guard BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                    BackgroundScheduler.shared.lastFollowUpCheck = Date()
                }
                try? await Task.sleep(for: .seconds(1800))
            }
        }
    }

    // MARK: - Ghost Detection Loop

    private func startGhostDetectionLoop(generation: UUID) {
        ghostTask?.cancel()
        ghostTask = Task.detached { [generation] in
            try? await Task.sleep(for: .seconds(120))

            while !Task.isCancelled {
                guard await BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                let db = AppDatabase.shared
                let appStore = ApplicationStore(database: db)
                let detector = GhostDetector(store: appStore)

                do {
                    guard await BackgroundScheduler.shared.ghostGate.acquire() else {
                        try? await Task.sleep(for: .seconds(60))
                        continue
                    }
                    guard await BackgroundScheduler.shared.isGenerationActive(generation) else {
                        await BackgroundScheduler.shared.ghostGate.release()
                        return
                    }
                    let ghosts = try await detector.detectGhosts(includeSample: false)
                    await BackgroundScheduler.shared.ghostGate.release()
                    if !ghosts.isEmpty {
                        await MainActor.run {
                            guard BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                            NotificationManager.shared.notifyGhostsDetected(count: ghosts.count)
                        }
                    }
                } catch {
                    await BackgroundScheduler.shared.ghostGate.release()
                    Logger(subsystem: "com.landit.app", category: "Scheduler")
                        .error("Scheduled ghost detection failed: \(error.localizedDescription)")
                }

                await MainActor.run {
                    guard BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                    BackgroundScheduler.shared.lastGhostCheck = Date()
                }
                try? await Task.sleep(for: .seconds(21600))
            }
        }
    }

    // MARK: - Countdown Notification Loop

    private func startCountdownLoop(generation: UUID) {
        countdownTask?.cancel()
        countdownTask = Task.detached { [generation] in
            try? await Task.sleep(for: .seconds(15))

            while !Task.isCancelled {
                guard await BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                let db = AppDatabase.shared
                let store = CountdownStore(database: db)

                do {
                    guard await BackgroundScheduler.shared.countdownGate.acquire() else {
                        try? await Task.sleep(for: .seconds(60))
                        continue
                    }
                    guard await BackgroundScheduler.shared.isGenerationActive(generation) else {
                        await BackgroundScheduler.shared.countdownGate.release()
                        return
                    }
                    let upcoming = try await store.fetchUpcoming()
                    await BackgroundScheduler.shared.countdownGate.release()
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyy-MM-dd"

                    let items = upcoming.filter(\.notificationsEnabled).compactMap { item -> (String, String, String, Date)? in
                        guard let date = formatter.date(from: item.interviewDate),
                              let interviewTime = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: date)
                        else { return nil }
                        return (item.id, item.company, item.role, interviewTime)
                    }

                    await MainActor.run {
                        guard BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                        for (id, company, role, time) in items {
                            NotificationManager.shared.scheduleInterviewCountdown(
                                countdownId: id,
                                company: company,
                                role: role,
                                date: time
                            )
                        }
                    }
                } catch {
                    await BackgroundScheduler.shared.countdownGate.release()
                    Logger(subsystem: "com.landit.app", category: "Scheduler")
                        .error("Scheduled countdown refresh failed: \(error.localizedDescription)")
                }

                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    // MARK: - Daily Database Backup Loop

    /// A scheduled backup is due when none has succeeded in the last 24 h.
    nonisolated static func isBackupDue(lastBackupAt: Date?, now: Date) -> Bool {
        guard let lastBackupAt else { return true }
        let elapsed = now.timeIntervalSince(lastBackupAt)
        // A clock that moved backwards also counts as due.
        return elapsed >= 24 * 3600 || elapsed < 0
    }

    /// Wait before the first backup check after the scheduler starts. Launch
    /// work gets 90 s to settle, but an overdue backup runs after 15 s so
    /// users who only open the app briefly still get one. The copy runs off
    /// the main thread and takes well under a second at typical sizes.
    nonisolated static func initialBackupDelay(lastBackupAt: Date?, now: Date) -> Duration {
        isBackupDue(lastBackupAt: lastBackupAt, now: now) ? .seconds(15) : .seconds(90)
    }

    private func startBackupLoop(generation: UUID) {
        backupTask?.cancel()
        backupTask = Task.detached { [generation] in
            let lastAtStart = UserDefaults.standard.object(forKey: UserDefaultsKey.lastDatabaseBackupAt) as? Date
            try? await Task.sleep(for: BackgroundScheduler.initialBackupDelay(lastBackupAt: lastAtStart, now: Date()))

            while !Task.isCancelled {
                guard await BackgroundScheduler.shared.isGenerationActive(generation) else { return }
                let defaults = UserDefaults.standard
                let last = defaults.object(forKey: UserDefaultsKey.lastDatabaseBackupAt) as? Date
                if BackgroundScheduler.isBackupDue(lastBackupAt: last, now: Date()) {
                    // Advisory only: BackupGate serializes backup and restore.
                    let restoring = await MainActor.run { RestoreCoordinator.shared.isRestoring }
                    if !restoring {
                        await BackgroundScheduler.runScheduledBackup(generation: generation)
                    }
                }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    nonisolated private static func runScheduledBackup(generation: UUID) async {
        let logger = Logger(subsystem: "com.landit.app", category: "Backup")
        let defaults = UserDefaults.standard
        do {
            let info = try await DatabaseBackupManager.live().createBackup(kind: .scheduled)
            guard await BackgroundScheduler.shared.isGenerationActive(generation) else { return }
            defaults.set(Date(), forKey: UserDefaultsKey.lastDatabaseBackupAt)
            defaults.removeObject(forKey: UserDefaultsKey.lastDatabaseBackupError)
            logger.info("Scheduled backup created: \(info.fileName, privacy: .private)")
        } catch {
            defaults.set(error.localizedDescription, forKey: UserDefaultsKey.lastDatabaseBackupError)
            logger.error("Scheduled backup failed: code \((error as NSError).code)")
        }
    }

    // MARK: - Restore quiesce / resume

    private var wasRunningBeforeRestore = false
    private var holdsGatesForRestore = false

    private var allGates: [BackgroundRunGate] {
        [discoveryGate, scoringGate, followUpGate, ghostGate, countdownGate]
    }

    /// Stops the loops and waits until every in-flight background job has
    /// released its gate, then holds all gates so nothing new can start.
    /// Throws `RestoreError.busy` (after releasing what it took and
    /// restarting the loops) if that takes longer than `timeout`.
    func quiesceForRestore(timeout: Duration = .seconds(30)) async throws {
        wasRunningBeforeRestore = isRunning
        stopAll()
        let deadline = ContinuousClock.now + timeout
        var acquired: [BackgroundRunGate] = []
        do {
            for gate in allGates {
                while !(await gate.acquire()) {
                    guard ContinuousClock.now < deadline else {
                        throw RestoreError.busy("background tasks")
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
                acquired.append(gate)
            }
        } catch {
            for gate in acquired { await gate.release() }
            if wasRunningBeforeRestore { startAll() }
            logger.error("Restore quiesce failed: code \((error as NSError).code)")
            throw error
        }
        holdsGatesForRestore = true
        logger.info("Background work quiesced for restore")
    }

    /// Undoes `quiesceForRestore()` after a restore failed before commit.
    func resumeAfterRestore() async {
        if holdsGatesForRestore {
            for gate in allGates { await gate.release() }
            holdsGatesForRestore = false
        }
        if wasRunningBeforeRestore { startAll() }
        wasRunningBeforeRestore = false
    }
}

// MARK: - Discovery Runner (runs off main thread)

private enum DiscoveryRunner {
    struct Result {
        let new: Int
        let total: Int
        let sourceCount: Int
        let failedSources: [SourceRunResult]
    }

    static func run(profile: UserProfile) async -> Result {
        let logger = Logger(subsystem: "com.landit.app", category: "Scheduler")
        logger.info("Running scheduled discovery")

        let db = AppDatabase.shared
        let store = ApplicationStore(database: db)

        var queries = profile.searchQueries.value
        if queries.isEmpty {
            queries = profile.targetRoles.value
        }
        let locations = profile.searchLocations.value
        let boards = CompanyBoardPreferences.load(from: .standard, scheduled: true)
        let ghSlugs = boards.map { $0["greenhouse"] ?? [] } ?? profile.greenhouseSlugs.value
        let leverSlugs = boards.map { $0["lever"] ?? [] } ?? profile.leverSlugs.value
        let careerPages = profile.customCareerPages.value
        let roleKeywords = profile.targetRoles.value

        guard !queries.isEmpty, AutomationConsent.discoveryAllowed() else {
            logger.info("No search queries or target roles configured, skipping discovery")
            return Result(new: 0, total: 0, sourceCount: 0, failedSources: [])
        }

        let config = DiscoveryConfig(
            queries: queries,
            locations: locations,
            distanceMiles: profile.searchDistanceMiles,
            resultsPerQuery: profile.searchResultsPerQuery,
            remoteOnly: profile.remoteOnly,
            greenhouseSlugs: ghSlugs,
            leverSlugs: leverSlugs,
            ashbySlugs: boards?["ashby"] ?? [],
            customCareerPages: careerPages,
            roleKeywords: roleKeywords
        )

        let selection = DiscoverySources()
        var sources = selection.keyless(config: config, scheduled: true, jobSpyReady: await selection.jobSpyReady())

        if let pair = try? AdzunaCredentials.load(from: KeychainService()) {
            sources.append(AdzunaSource(appId: pair.appId, appKey: pair.appKey))
        }

        let sourceCount = sources.count
        let pipeline = DiscoveryPipeline(
            sources: sources,
            scorer: nil,
            store: store,
            profile: profile
        )

        let result = await pipeline.run(config: config)
        logger.info("Discovery complete: \(result.new) new jobs from \(result.total) total")
        return Result(
            new: result.new,
            total: result.total,
            sourceCount: sourceCount,
            failedSources: result.failedSources
        )
    }
}

// MARK: - Scoring Runner (runs off main thread)

private enum ScoringRunner {
    struct Result {
        let scored: Int
        let aboveThreshold: Int
    }

    static func run(profile: UserProfile, provider: AIProvider) async -> Result {
        let logger = Logger(subsystem: "com.landit.app", category: "Scheduler")
        let db = AppDatabase.shared
        let appStore = ApplicationStore(database: db)

        // Background AI scoring never sees sample rows (KIN-18).
        let unscored = (try? await appStore.fetchAll(status: .discovered, limit: 20, includeSample: false, forScoring: true)) ?? []
        guard !unscored.isEmpty else { return Result(scored: 0, aboveThreshold: 0) }

        guard let resolved = await MainActor.run(body: { () -> (client: AIClientProtocol, modelID: String)? in
            guard AutomationConsent.allowsScoring(provider),
                  let client = AIClientFactory.make(provider) else { return nil }
            return (client, AIProviderRouter.shared.resolve(feature: .scoring).model.id)
        }) else {
            return Result(scored: 0, aboveThreshold: 0)
        }
        let scorer = JobScorer(aiClient: resolved.client, modelID: resolved.modelID)

        var scoredCount = 0
        var aboveThreshold = 0

        for app in unscored {
            guard !Task.isCancelled, await AutomationConsent.allowsScoring(provider) else { break }

            let job = DiscoveredJob(
                id: app.id,
                title: app.title,
                company: app.company,
                location: app.location,
                url: app.url,
                applyUrl: app.applyUrl,
                platform: app.platform,
                description: app.description,
                department: app.department,
                metadata: [:],
                datePosted: app.datePosted,
                salaryMin: app.salaryMin,
                salaryMax: app.salaryMax
            )

            if let result = try? await scorer.score(job: job, profile: profile) {
                do {
                    if try await appStore.saveScoreIfDiscovered(id: app.id, result: result, minimum: profile.minMatchScore) {
                        scoredCount += 1
                        if result.score >= profile.minMatchScore { aboveThreshold += 1 }
                    }
                } catch {
                    logger.error("Failed to persist score for \(app.id): \(error.localizedDescription)")
                }
            }

            // Rate limit — don't hammer the AI API
            try? await Task.sleep(for: .seconds(2))
        }

        logger.info("Scoring complete: \(scoredCount) scored, \(aboveThreshold) above threshold")
        return Result(scored: scoredCount, aboveThreshold: aboveThreshold)
    }
}
