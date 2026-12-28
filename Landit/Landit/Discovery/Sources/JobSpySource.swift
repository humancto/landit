import Foundation
import os
import CryptoKit

/// JobSpy source — runs python-jobspy via Process, no server needed.
/// Requires: python3 with `python-jobspy` package installed.
final class JobSpySource: JobSource, @unchecked Sendable {
    typealias ProcessExecutor = @Sendable (_ pythonPath: String, _ scriptPath: String, _ input: Data) async throws -> Data

    let name = "JobSpy"
    var isEnabled = true
    private let logger = Logger(subsystem: "com.landit.app", category: "JobSpy")
    private let pythonPathOverride: String?
    private let scriptPathOverride: String?
    private let processExecutor: ProcessExecutor?

    /// Overrides are internal test seams. Production uses the bundled script
    /// and a locally installed python-jobspy runtime.
    init(
        pythonPath: String? = nil,
        scriptPath: String? = nil,
        processExecutor: ProcessExecutor? = nil
    ) {
        self.pythonPathOverride = pythonPath
        self.scriptPathOverride = scriptPath
        self.processExecutor = processExecutor
    }

    /// Max variants per original query when expanding. Higher values surface
    /// more jobs but burn scraper budget and trigger rate limits. 3 is the
    /// sweet spot based on empirical testing — "software engineer" → itself
    /// plus "software developer" plus "software eng".
    private static let maxVariantsPerQuery = 3

    /// Max total concurrent Python processes. JobSpy is CPU-heavy (headless
    /// browser) and LinkedIn blocks aggressive parallelism. 3 avoids 429s.
    private static let maxConcurrentSearches = 3

    func discover(config: DiscoveryConfig) async throws -> [DiscoveredJob] {
        try await discoverWithDiagnostics(config: config).jobs
    }

    func discoverWithDiagnostics(config: DiscoveryConfig) async throws -> DiscoveryBatch {
        logger.info("JobSpy: starting with \(config.queries.count) queries, \(config.locations.count) locations")

        // Fail the source explicitly when its optional local runtime is not
        // installed. Returning a successful empty list hides setup failures
        // in the discovery report.
        guard let pythonPath = findPython() else { throw JobSpyError.unavailable("Python 3 with python-jobspy is not installed") }
        guard let scriptPath = findScript() else { throw JobSpyError.unavailable("Bundled JobSpy runner is missing") }

        // Expand each user query into synonym variants (capped).
        // E.g. "software engineer" → ["software engineer", "software developer", "software eng"]
        // Keyword sources already get this via DiscoveryPipeline; JobSpy needs
        // its own call because search engines consume the raw query string,
        // not the keyword filter list.
        let expandedQueries = Self.expandForJobSpy(config.queries)
        let locations = config.locations.isEmpty ? [""] : config.locations
        let combos: [(query: String, location: String)] = expandedQueries.flatMap { q in
            locations.map { (query: q, location: $0) }
        }

        // Keep only counts and sanitized errors. Never persist searches,
        // locations, subprocess output or local paths in a debug file.
        var seenURLs = Set<String>()
        var allJobs: [DiscoveredJob] = []
        var failures: [String] = []
        struct SearchOutcome: Sendable {
            let jobs: [DiscoveredJob]
            let errorMessage: String?
        }

        await withTaskGroup(of: SearchOutcome.self) { group in
            var iterator = combos.makeIterator()
            func enqueue(_ combo: (query: String, location: String)) {
                group.addTask {
                    do {
                        let batch = try await self.search(
                            pythonPath: pythonPath, scriptPath: scriptPath,
                            query: combo.query, location: combo.location,
                            resultsWanted: config.resultsPerQuery,
                            distance: config.distanceMiles, isRemote: config.remoteOnly
                        )
                        return SearchOutcome(jobs: batch.jobs, errorMessage: batch.warning)
                    } catch let error as JobSpyError {
                        return SearchOutcome(jobs: [], errorMessage: error.localizedDescription)
                    } catch {
                        return SearchOutcome(jobs: [], errorMessage: "Couldn’t run the local Python process")
                    }
                }
            }
            for _ in 0..<Self.maxConcurrentSearches {
                guard let combo = iterator.next() else { break }
                enqueue(combo)
            }
            while let outcome = await group.next() {
                if let message = outcome.errorMessage { failures.append(message) }
                for job in outcome.jobs {
                    let key = job.url ?? job.applyUrl ?? job.id
                    if seenURLs.insert(key).inserted { allJobs.append(job) }
                }
                if !Task.isCancelled, let combo = iterator.next() { enqueue(combo) }
            }
        }
        try Task.checkCancellation()

        if !failures.isEmpty {
            if !allJobs.isEmpty {
                return DiscoveryBatch(jobs: allJobs, warning: "Some JobSpy searches were unavailable.")
            }
            let summary = failures.prefix(3).joined(separator: "; ")
            let suffix = failures.count > 3 ? " (+\(failures.count - 3) more)" : ""
            throw JobSpyError.partialFailure(
                "\(failures.count) search\(failures.count == 1 ? "" : "es") failed: \(summary)\(suffix)"
            )
        }

        return DiscoveryBatch(jobs: allJobs)
    }

    /// Expand user queries using QueryExpander, but cap variants per original
    /// to keep scraping budget bounded. Unlike keyword sources, each variant
    /// here costs a full Python process + scraper round-trip.
    private static func expandForJobSpy(_ queries: [String]) -> [String] {
        guard !queries.isEmpty else { return [] }
        var result: [String] = []
        var seen = Set<String>()
        for original in queries {
            let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // Always keep the user's original query first.
            let normOriginal = QueryExpander.normalize(trimmed)
            if seen.insert(normOriginal).inserted {
                result.append(trimmed)
            }
            // Then add up to (maxVariantsPerQuery - 1) synonym variants.
            let expanded = QueryExpander.expand([trimmed])
            var added = 1 // the original counts as 1
            for variant in expanded {
                if added >= maxVariantsPerQuery { break }
                let norm = QueryExpander.normalize(variant)
                if seen.insert(norm).inserted {
                    result.append(variant)
                    added += 1
                }
            }
        }
        return result
    }

    private func search(
        pythonPath: String,
        scriptPath: String,
        query: String,
        location: String,
        resultsWanted: Int,
        distance: Int,
        isRemote: Bool
    ) async throws -> DiscoveryBatch {
        let request: [String: Any] = [
            "query": query,
            "location": location,
            // ZipRecruiter, Google, Glassdoor disabled — all three have
            // upstream outages in python-jobspy 1.1.82 (tracked in
            // speedyapply/JobSpy#302). ZR + Google are Cloudflare-walled
            // (both their site and mobile API return HTTP 403 cf-waf);
            // Glassdoor returns HTTP 400 "location not parsed". Leaving
            // them enabled just produces empty "JobSpy · X: 0 jobs" rows
            // in the UI. Re-add once upstream ships fixes — until then
            // we rely on Indeed + LinkedIn for search-engine coverage.
            "sites": ["indeed", "linkedin"],
            "results_wanted": resultsWanted,
            "distance": distance,
            "is_remote": isRemote,
            "country_indeed": "USA",
        ]

        let inputData: Data
        do {
            inputData = try JSONSerialization.data(withJSONObject: request)
        } catch {
            throw JobSpyError.processFailed("Could not encode search request")
        }

        let output: Data
        if let processExecutor {
            output = try await processExecutor(pythonPath, scriptPath, inputData)
        } else {
            output = try await runProcess(pythonPath: pythonPath, scriptPath: scriptPath, input: inputData)
        }
        return try parseOutput(output)
    }

    // MARK: - Process Execution

    private func runProcess(pythonPath: String, scriptPath: String, input: Data) async throws -> Data {
        let result = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: pythonPath),
            arguments: [scriptPath],
            standardInput: input,
            timeout: 120
        )
        if result.timedOut {
            throw JobSpyError.processFailed("Scraper timed out after 120 seconds")
        }
        guard result.terminationStatus == 0 else {
            throw JobSpyError.processFailed("Python exited with status \(result.terminationStatus)")
        }
        return result.stdout
    }

    // MARK: - Parse Output

    private func parseOutput(_ data: Data) throws -> DiscoveryBatch {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw JobSpyError.invalidOutput("JobSpy returned invalid JSON")
        }

        if let error = json["error"] as? String, !error.isEmpty {
            if error == "python-jobspy not installed. Run: pip3 install python-jobspy" {
                throw JobSpyError.unavailable("Python 3 with python-jobspy is not installed")
            }
            throw JobSpyError.processFailed("The local scraper rejected the search request")
        }
        guard let jobs = json["jobs"] as? [[String: Any]] else {
            throw JobSpyError.invalidOutput("JobSpy response did not contain a jobs array")
        }

        let parsed = jobs.compactMap { job -> DiscoveredJob? in
            guard let title = job["title"] as? String,
                  !title.isEmpty else { return nil }

            let company = job["company_name"] as? String
                ?? job["company"] as? String
                ?? "Unknown"

            let jobUrl = job["job_url"] as? String
            guard let jobUrl, jobUrl.hasPrefix("http") else { return nil }

            // Prefer the explicit tag from jobspy_search.py (always present) over
            // JobSpy's `site` field which is inconsistent across versions.
            let site = (job["_landit_site"] as? String)
                ?? (job["site"] as? String)
                ?? "unknown"
            let location = job["location"] as? String
            let description = job["description"] as? String ?? ""
            let salaryMin = (job["min_amount"] as? Double).map(Int.init)
                ?? (job["min_amount"] as? Int)
            let salaryMax = (job["max_amount"] as? Double).map(Int.init)
                ?? (job["max_amount"] as? Int)
            let datePosted = job["date_posted"] as? String
            let applyUrl = job["job_url_direct"] as? String ?? jobUrl
            let companyUrl = job["company_url_direct"] as? String

            // IMPORTANT: `String.hashValue` is NOT stable across process runs
            // (Swift seeds the hash randomly). Using it here meant the same
            // job got a different ID on every discovery pass, defeating the
            // "already seen" filter and inflating the applications table.
            // Use a stable SHA256 prefix keyed on the canonical URL so the
            // ID is deterministic across runs, devices, and Swift versions.
            let id = "jobspy_\(site)_\(Self.stableHash(jobUrl))"

            return DiscoveredJob(
                id: id,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                company: company.trimmingCharacters(in: .whitespacesAndNewlines),
                location: location,
                url: jobUrl,
                applyUrl: applyUrl,
                platform: "jobspy_\(site)",
                description: String(description.prefix(5000)),
                department: "",
                metadata: [
                    "source": site,
                    "company_url": companyUrl ?? "",
                    "remote": job["is_remote"] as? Bool == true ? "true" : "false",
                ],
                datePosted: datePosted,
                salaryMin: salaryMin,
                salaryMax: salaryMax
            )
        }
        // Python warnings can include URLs and query text. Never propagate them.
        let hasWarnings = (json["warnings"] as? [String])?.isEmpty == false
        return DiscoveryBatch(jobs: parsed, warning: hasWarnings ? "A JobSpy site did not respond." : nil)
    }

    // MARK: - Python Discovery

    /// Find python3 with python-jobspy already installed.
    ///
    /// Landit must not silently execute `pip install` from a downloaded app:
    /// it mutates the user's machine, needs network access, and makes a source
    /// status probe unexpectedly expensive. Installation is an explicit user
    /// setup step shown in the Discovery UI.
    private func findPython() -> String? {
        if let pythonPathOverride,
           FileManager.default.fileExists(atPath: pythonPathOverride) {
            return pythonPathOverride
        }

        // Check cached path first
        let savedPath = UserDefaults.standard.string(forKey: "python3_path") ?? ""
        if !savedPath.isEmpty && FileManager.default.fileExists(atPath: savedPath) {
            if hasJobSpy(pythonPath: savedPath) {
                return savedPath
            }
            // Cached path lost jobspy (e.g. Python upgrade) — clear and re-scan
            UserDefaults.standard.removeObject(forKey: "python3_path")
        }

        // Common python3 locations — prefer Homebrew/newer versions over system Python
        let candidates = [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3.13",
            "/usr/local/bin/python3.12",
            "/usr/local/bin/python3.11",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ]

        for path in candidates {
            guard FileManager.default.fileExists(atPath: path) else { continue }

            if hasJobSpy(pythonPath: path) {
                UserDefaults.standard.set(path, forKey: "python3_path")
                return path
            }

            logger.info("Python found, but python-jobspy is not installed")
        }

        return nil
    }

    /// Check if python-jobspy is importable
    private func hasJobSpy(pythonPath: String) -> Bool {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: pythonPath)
        check.arguments = ["-c", "import jobspy"]
        let pipe = Pipe()
        check.standardOutput = pipe
        check.standardError = pipe
        do {
            try check.run()
            check.waitUntilExit()
            return check.terminationStatus == 0
        } catch {
            return false
        }
    }


    /// Deterministic 16-char hex hash for stable IDs across process runs.
    /// Collision risk at 16 hex chars (64 bits) is negligible for our scale.
    static func stableHash(_ input: String) -> String {
        let data = Data(input.utf8)
        let digest = SHA256.hash(data: data)
        // Take first 8 bytes → 16 hex chars. Plenty of entropy for IDs.
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Find the bundled jobspy_search.py script
    private func findScript() -> String? {
        if let scriptPathOverride,
           FileManager.default.fileExists(atPath: scriptPathOverride) {
            return scriptPathOverride
        }

        #if DEBUG
        // Env var override — used by integration tests where Bundle.main
        // points at the xctest runner, not the app.
        // Guarded to prevent arbitrary script execution in release builds.
        if let override = ProcessInfo.processInfo.environment["LANDIT_JOBSPY_SCRIPT"],
           FileManager.default.fileExists(atPath: override) {
            return override
        }
        #endif

        // Check main bundle first
        if let bundled = Bundle.main.path(forResource: "jobspy_search", ofType: "py") {
            return bundled
        }

        // Check SPM resource sub-bundle (Landit_Landit.bundle)
        let execDir = Bundle.main.bundlePath
        let candidates = [
            "\(execDir)/Contents/Resources/Landit_Landit.bundle/jobspy_search.py",
            "\(execDir)/Contents/Resources/jobspy_search.py",
            "\(execDir)/../Landit/Resources/jobspy_search.py",
        ]
        for path in candidates {
            if FileManager.default.fileExists(atPath: path) {
                return path
            }
        }

        #if DEBUG
        // Dev fallback: source tree (guarded to avoid leaking build path in release binaries)
        let sourceTree = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/jobspy_search.py")
        if FileManager.default.fileExists(atPath: sourceTree.path) {
            return sourceTree.path
        }
        #endif

        return nil
    }
}

// MARK: - Availability Check

extension JobSpySource {
    /// Check if JobSpy is available without blocking the main actor.
    /// The underlying Python import/install probe is synchronous because it is
    /// performed by Process, so isolate it on a utility task.
    static func isAvailable() async -> Bool {
        await Task.detached(priority: .utility) {
            JobSpySource().findPython() != nil
        }.value
    }

    /// Human-readable status for Settings UI
    static func statusMessage() async -> (available: Bool, message: String) {
        let source = JobSpySource()
        if let path = await Task.detached(priority: .utility, operation: { source.findPython() }).value {
            return (true, "Ready — using \(path)")
        }
        // Check if Python exists at all
        let pythonPaths = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        let hasPython = pythonPaths.contains { FileManager.default.fileExists(atPath: $0) }
        if hasPython {
            return (false, "Python found, but JobSpy is not installed — run: pip3 install python-jobspy")
        }
        return (false, "Python 3 not found on this Mac")
    }
}

enum JobSpyError: Error, LocalizedError {
    case unavailable(String)
    case processFailed(String)
    case partialFailure(String)
    case invalidOutput(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return "JobSpy unavailable: \(message)"
        case .processFailed(let msg): return "JobSpy process failed: \(msg)"
        case .partialFailure(let msg): return "JobSpy partially failed: \(msg)"
        case .invalidOutput(let msg): return "JobSpy invalid output: \(msg)"
        }
    }
}
