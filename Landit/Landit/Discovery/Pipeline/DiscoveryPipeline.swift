import Foundation
import os

struct DiscoveryResult: Sendable {
    let total: Int
    let unique: Int
    let new: Int
    let saved: Int          // jobs actually persisted
    let saveErrors: Int     // save attempts that threw
    let scored: Int
    let sourceResults: [SourceRunResult]
    let durationSeconds: Double
    let funnel: DiscoveryFunnel

    var failedSources: [SourceRunResult] {
        sourceResults.filter { $0.status.isFailure }
    }

    var successfulSources: [SourceRunResult] {
        sourceResults.filter { !$0.status.isFailure }
    }
}

actor DiscoveryPipeline {
    private let sources: [JobSource]
    private let deduplicator = JobDeduplicator()
    private let scorer: JobScorer?
    private let store: ApplicationStore
    private let profile: UserProfile
    private let logger = Logger(subsystem: "com.landit.app", category: "Discovery")

    init(sources: [JobSource], scorer: JobScorer?, store: ApplicationStore, profile: UserProfile) {
        self.sources = sources
        self.scorer = scorer
        self.store = store
        self.profile = profile
    }

    /// Some sources return their entire feed. Require an explicit remote
    /// signal and ignore incidental mentions in free-form descriptions.
    private static func supportsRemote(_ job: DiscoveredJob) -> Bool {
        let text = "\(job.title) \(job.location ?? "")".lowercased()
        if text.range(of: #"\b(?:non[ -]?remote|(?:no|not)(?: fully)? remote|remote (?:not|unavailable)|(?:hybrid|on[ -]?site|in[ -]?office) only)\b"#,
                      options: .regularExpression) != nil { return false }
        if job.platform == "remoteok" || job.metadata["remote"] == "true" { return true }
        if text.range(of: #"\b(remote|wfh|work from home|work from anywhere)\b"#,
                      options: .regularExpression) != nil { return true }
        // The two built-in search clients apply a server-side remote filter.
        return (job.platform == "indeed" || job.platform == "linkedin")
            && text.range(of: #"\b(hybrid|on[ -]?site|in[ -]?office)\b"#, options: .regularExpression) == nil
    }

    func run(config: DiscoveryConfig, onSourceComplete: (@Sendable (SourceRunResult) -> Void)? = nil) async -> DiscoveryResult {
        let pipelineStart = CFAbsoluteTimeGetCurrent()

        var config = config
        if !config.locations.isEmpty && config.locations.allSatisfy({
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "remote"
        }) {
            config.remoteOnly = true
        }

        // 0. Prepare two configs:
        //    - Original queries for search-engine sources (Himalayas, JobSpy, Indeed, LinkedIn, Adzuna)
        //      These sources handle synonyms natively — expanding just wastes API calls.
        //    - Expanded keywords for keyword-matching sources (Greenhouse, Lever, CareerPage)
        let expandedKeywords = QueryExpander.expandToKeywords(config.queries)
        let keywordConfig = DiscoveryConfig(
            queries: config.queries,
            locations: config.locations,
            distanceMiles: config.distanceMiles,
            resultsPerQuery: config.resultsPerQuery,
            remoteOnly: config.remoteOnly,
            greenhouseSlugs: config.greenhouseSlugs,
            leverSlugs: config.leverSlugs,
            ashbySlugs: config.ashbySlugs,
            customCareerPages: config.customCareerPages,
            roleKeywords: expandedKeywords.isEmpty ? config.roleKeywords : (config.roleKeywords + expandedKeywords)
        )

        // 1. Discover from all enabled sources concurrently — with per-source diagnostics & retry
        // Only true search engines get original queries (they handle relevance natively).
        // RemoteOK and HN return ALL jobs — they need keyword filtering like Greenhouse/Lever.
        let searchEngineSources: Set<String> = ["Himalayas", "JobSpy", "Indeed", "LinkedIn", "Adzuna"]

        let rawSourceResults = await withTaskGroup(of: SourceRunResult.self) { group in
            for source in sources where source.isEnabled {
                let sourceConfig = searchEngineSources.contains(source.name) ? config : keywordConfig
                group.addTask { [logger] in
                    await Self.runSourceWithRetry(source: source, config: sourceConfig, logger: logger)
                }
            }
            var results: [SourceRunResult] = []
            for await result in group {
                results.append(result)
                onSourceComplete?(result)
            }
            return results
        }

        // Expand JobSpy into per-site rows so the UI shows separate
        // Indeed / LinkedIn counts instead of one opaque "JobSpy" bucket.
        let sourceResults = Self.expandJobSpyResults(rawSourceResults)

        // Log per-source results
        for sr in sourceResults {
            let statusIcon = sr.status.isFailure ? "x" : "ok"
            logger.info("  [\(statusIcon)] \(sr.sourceName): \(sr.jobCount) jobs in \(String(format: "%.1f", sr.durationSeconds))s")
            if let err = sr.errorMessage {
                logger.warning("  \(sr.sourceName) error: \(err)")
            }
        }

        let allJobs = sourceResults.flatMap { $0.jobs }

        // 2. Deduplicate
        // If a board and an aggregator both list a role, retain the copy
        // with remote evidence when the user requests only remote work.
        let remoteIDs = config.remoteOnly ? Set(allJobs.filter(Self.supportsRemote).map(\.id)) : []
        let deduped = deduplicator.deduplicate(allJobs, preferring: remoteIDs)
        logger.info("Discovery pipeline: \(allJobs.count) raw → \(deduped.count) after dedup")

        // 2b. Post-fetch location filter — uses LocationMatcher which handles
        // state abbreviations, metro area phrasings, US-wide postings, etc.
        let locationFiltered: [DiscoveredJob]
        if config.remoteOnly {
            locationFiltered = deduped.filter { remoteIDs.contains($0.id) }
        } else if config.locations.isEmpty {
            locationFiltered = deduped
        } else {
            locationFiltered = deduped.filter {
                LocationMatcher.matches(jobLocation: $0.location, targets: config.locations)
            }
        }

        logger.info("Discovery pipeline: \(deduped.count) deduped → \(locationFiltered.count) after location filter")

        // 2c. Visa sponsorship filter
        let unique = locationFiltered.filter { job in
            !VisaFilter.shouldExclude(description: job.description, authorization: profile.workAuth)
        }
        logger.info("Discovery pipeline: \(locationFiltered.count) location-filtered → \(unique.count) after visa filter")

        // 3. Filter already seen + ignored — batch DB reads instead of N+1 per-job queries.
        // On a read failure we fail closed. Treating all jobs as unseen would
        // let the later upsert overwrite a user's existing record.
        let allIds = Set(unique.map(\.id))
        let existingIds: Set<String>
        do {
            if sources.contains(where: { $0 is HimalayasSource }) {
                try await store.retireHimalayas()
            }
            existingIds = try await store.previouslyDiscovered(unique)
        } catch {
            logger.error("Discovery history check failed: \(error.localizedDescription) — skipping persistence for this run")
            existingIds = allIds
        }

        let unseenJobs = unique.filter { !existingIds.contains($0.id) }
        let alreadySeenCount = unique.count - unseenJobs.count

        let allHashes = Set(unseenJobs.map { IgnoreList.makeHash(title: $0.title, company: $0.company) })
        let ignoredHashes: Set<String>
        do {
            ignoredHashes = try await store.fetchIgnoredHashes(allHashes)
        } catch {
            logger.error("fetchIgnoredHashes failed: \(error.localizedDescription) — treating all as NOT ignored")
            ignoredHashes = []
        }

        let newJobs = unseenJobs.filter { !ignoredHashes.contains(IgnoreList.makeHash(title: $0.title, company: $0.company)) }
        let ignoredCount = unseenJobs.count - newJobs.count
        logger.info("Discovery pipeline: \(unique.count) unique → \(newJobs.count) new (already seen: \(alreadySeenCount), ignored: \(ignoredCount))")

        // 4. Store as discovered — insert-only in a single transaction. A
        // duplicate race must fail rather than overwrite a user's edits.
        let appsToSave = newJobs.map { job -> Application in
            var app = Application.new(
                id: job.id,
                title: job.title,
                company: job.company,
                platform: job.platform,
                url: job.url,
                applyUrl: job.applyUrl,
                location: job.location,
                description: job.description,
                department: job.department
            )
            if job.platform == "himalayas" {
                app.source = "Himalayas"
                // This dictionary contains only typed listing details, never
                // a search query, profile, or the raw provider response.
                if let data = try? JSONEncoder().encode(job.metadata) {
                    app.metadata = String(decoding: data, as: UTF8.self)
                }
            }
            app.salaryMin = job.salaryMin
            app.salaryMax = job.salaryMax
            app.datePosted = job.datePosted
            return app
        }
        var savedCount = 0
        var saveErrorCount = 0
        var savedIds = Set<String>()
        do {
            try await store.insertAll(appsToSave)
            savedCount = appsToSave.count
            savedIds = Set(appsToSave.map(\.id))
        } catch {
            logger.error("Discovery pipeline: batch save failed — \(error.localizedDescription). Falling back to per-job save.")
            // Fallback: save one-by-one so partial success is possible
            for app in appsToSave {
                do {
                    try await store.insert(app)
                    savedCount += 1
                    savedIds.insert(app.id)
                } catch {
                    saveErrorCount += 1
                    logger.error("Failed to save a discovered job (code \((error as NSError).code))")
                }
            }
        }
        logger.info("Discovery pipeline: \(newJobs.count) new → \(savedCount) saved (\(saveErrorCount) errors)")

        // 5. Score — only score jobs that actually landed in the DB.
        // Scoring a job we failed to save would update a nonexistent row.
        let jobsToScore = newJobs.filter { savedIds.contains($0.id) }
        var scoredCount = 0
        if let scorer {
            for job in jobsToScore where job.platform != "himalayas" {
                guard !Task.isCancelled else { break }
                do {
                    let result = try await scorer.score(job: job, profile: profile)
                    if try await store.saveScoreIfDiscovered(id: job.id, result: result, minimum: profile.minMatchScore) {
                        scoredCount += 1
                    }
                } catch {
                    logger.error("Could not score discovered job: \((error as NSError).code)")
                }
            }
        }

        let totalDuration = CFAbsoluteTimeGetCurrent() - pipelineStart
        logger.info("Discovery pipeline completed in \(String(format: "%.1f", totalDuration))s — \(newJobs.count) new jobs")

        let funnel = DiscoveryFunnel(
            raw: allJobs.count,
            afterDedup: deduped.count,
            afterLocation: locationFiltered.count,
            afterVisa: unique.count,
            afterSeen: newJobs.count,
            saved: savedCount,
            saveErrors: saveErrorCount
        )

        return DiscoveryResult(
            total: allJobs.count,
            unique: unique.count,
            new: newJobs.count,
            saved: savedCount,
            saveErrors: saveErrorCount,
            scored: scoredCount,
            sourceResults: sourceResults,
            durationSeconds: totalDuration,
            funnel: funnel
        )
    }

    // MARK: - JobSpy Per-Site Expansion

    /// JobSpy currently wraps two working scrapers (Indeed, LinkedIn).
    /// ZipRecruiter, Google, and Glassdoor are disabled upstream — see
    /// JobSpySource.swift site-list comment. The top-level SourceRunResult
    /// reports a single count for the bucket, which hides which engine
    /// actually returned data. We split it into separate rows so the UI
    /// shows truthful per-engine counts.
    ///
    /// Uses `job.platform` (set to "jobspy_indeed" / "jobspy_linkedin" in
    /// JobSpySource.parseOutput). If JobSpy returned zero jobs we keep the
    /// single row so errors stay visible.
    private static func expandJobSpyResults(_ raw: [SourceRunResult]) -> [SourceRunResult] {
        var out: [SourceRunResult] = []
        for sr in raw {
            guard sr.sourceName == "JobSpy", !sr.jobs.isEmpty else {
                out.append(sr)
                continue
            }
            // Group jobs by their sub-platform (jobspy_indeed, jobspy_linkedin, ...)
            var grouped: [String: [DiscoveredJob]] = [:]
            for job in sr.jobs {
                let key = job.platform.hasPrefix("jobspy_")
                    ? String(job.platform.dropFirst("jobspy_".count))
                    : "other"
                grouped[key, default: []].append(job)
            }
            // Preserve stable ordering: Indeed → LinkedIn → any future tag.
            let order = ["indeed", "linkedin"]
            let orderedKeys = order.filter { grouped[$0] != nil } +
                grouped.keys.filter { !order.contains($0) }.sorted()

            // Distribute the bucket's total duration proportionally so the UI
            // reflects roughly how long each sub-engine took (they ran in
            // parallel but we don't have per-site timing from the Python side).
            let totalCount = sr.jobs.count
            for key in orderedKeys {
                guard let jobs = grouped[key] else { continue }
                let displayName: String = {
                    switch key {
                    case "indeed": return "JobSpy · Indeed"
                    case "linkedin": return "JobSpy · LinkedIn"
                    default: return "JobSpy · \(key.capitalized)"
                    }
                }()
                let share = totalCount > 0 ? Double(jobs.count) / Double(totalCount) : 0
                out.append(SourceRunResult(
                    sourceName: displayName,
                    jobs: jobs,
                    status: jobs.isEmpty ? .empty : sr.status,
                    durationSeconds: sr.durationSeconds * share,
                    errorMessage: sr.errorMessage
                ))
            }
        }
        return out
    }

    // MARK: - Source Execution with Retry

    /// Per-source retry with exponential backoff.
    ///
    /// NetworkManager already retries transient HTTP failures (timeouts, 429,
    /// 5xx) inside a single source call. This outer loop exists for failures
    /// that escape NetworkManager: Python-process crashes (JobSpy), parse
    /// errors, auth failures, and terminal 4xx that might clear on re-auth.
    ///
    /// Total attempts: 2 (1 original + 1 retry with 2s backoff + jitter).
    /// Bumping to 3 would double worst-case discovery time on a fully-failing
    /// source, which hurts the demo feel more than it helps reliability.
    private static func runSourceWithRetry(
        source: JobSource,
        config: DiscoveryConfig,
        logger: Logger
    ) async -> SourceRunResult {
        let start = CFAbsoluteTimeGetCurrent()
        // Never replay a metered search, including a partially successful batch.
        let maxAttempts = source.allowsPipelineRetry ? 2 : 1

        var lastError: Error?
        for attempt in 1...maxAttempts {
            do {
                let batch = try await source.discoverWithDiagnostics(config: config)
                let jobs = batch.jobs
                let duration = CFAbsoluteTimeGetCurrent() - start
                let status: SourceRunStatus = {
                    if batch.warning != nil { return .partial }
                    if jobs.isEmpty { return .empty }
                    return attempt == 1 ? .success : .retriedThenSuccess
                }()
                return SourceRunResult(
                    sourceName: source.name,
                    jobs: jobs,
                    status: status,
                    durationSeconds: duration,
                    errorMessage: batch.warning
                )
            } catch {
                lastError = error
                if Task.isCancelled || error is CancellationError { break }
                if case NetworkError.cancelled = error { break }
                logger.warning("\(source.name) failed (attempt \(attempt)/\(maxAttempts)): \(error.localizedDescription)")
                if attempt < maxAttempts {
                    // Exponential backoff with jitter: 2s + 0-1s jitter on retry 1
                    let base = pow(2.0, Double(attempt))
                    let jitter = Double.random(in: 0...1)
                    try? await Task.sleep(for: .seconds(base + jitter))
                }
            }
        }

        let duration = CFAbsoluteTimeGetCurrent() - start
        let msg = lastError?.localizedDescription ?? "unknown error"
        logger.error("\(source.name) failed after \(maxAttempts) attempts: \(msg)")
        return SourceRunResult(
            sourceName: source.name,
            jobs: [],
            status: maxAttempts > 1 ? .retriedThenFailed : .failed,
            durationSeconds: duration,
            errorMessage: msg
        )
    }
}
