import Foundation
import os

/// Runs the Playwright auto_apply.py script via Process(), mirroring the
/// JobSpy integration pattern. Opens a headed Chromium browser, fills the
/// form, and leaves it for human review — does NOT click Submit.
///
/// Supports the ATSes with a maintained fill script (Greenhouse, Lever, and
/// Ashby). Refuses hostile/unknown ATSes and never runs headless submission.
@MainActor
final class PlaywrightApplyRunner {
    static let shared = PlaywrightApplyRunner()

    private let logger = Logger(subsystem: "com.landit.app", category: "PlaywrightApply")

    struct Result: Sendable {
        let status: String       // "filled", "submitted", "error"
        let filledCount: Int
        let filledFields: [String]
        let skippedFields: [String]
        let submitted: Bool
        let observedURL: String?
        let error: String?
    }

    /// Run the Playwright auto-apply for a single job.
    ///
    /// - Parameters:
    ///   - url: The job application URL (must be Greenhouse, Lever, or Ashby)
    ///   - ats: Detected ATS kind
    ///   - answers: The user's Answer Vault
    ///   - company: Company name for template expansion
    ///   - role: Role title for template expansion
    /// - Returns: Result with fill count and any errors
    func run(
        url: URL,
        ats: ATSKind,
        answers: ApplicationAnswers,
        company: String,
        role: String
    ) async -> Result {
        guard ats.hasFillScript else {
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: "No maintained fill script exists for \(ats.displayName). Apply manually.")
        }

        guard !ats.isHostile else {
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: "\(ats.displayName) blocks automated browsers — apply manually to protect your account.")
        }

        guard ATSDetector.isCompatibleApplicationURL(url, with: ats) else {
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: "The application URL does not belong to the detected \(ats.displayName) ATS.")
        }

        let preflight = answers.preflight()
        guard preflight.canOpen else {
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: preflight.errors.joined(separator: "; "))
        }

        guard let pythonPath = await findPython() else {
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: "Python 3 not found. Install Python and run: pip install playwright && python -m playwright install chromium")
        }

        guard let scriptPath = findScript() else {
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: "auto_apply.py not found in app bundle.")
        }

        // Build the input JSON
        let answersJSON = answers.asCommonAnswersJSON()
        guard let answersDict = try? JSONSerialization.jsonObject(with: Data(answersJSON.utf8)) as? [String: Any] else {
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: "Failed to serialize answers.")
        }

        let request: [String: Any] = [
            "url": url.absoluteString,
            "ats": ats.rawValue,
            "answers": answersDict,
            "company": company,
            "role": role,
            "headless": false,
            "timeout_ms": 60000,
            "preflight_warnings": preflight.warnings,
        ]

        guard let inputData = try? JSONSerialization.data(withJSONObject: request) else {
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: "Failed to serialize request.")
        }

        logger.info("Starting Playwright apply: ats=\(ats.rawValue)")

        do {
            let output = try await runProcess(pythonPath: pythonPath, scriptPath: scriptPath, input: inputData)
            return parseOutput(output)
        } catch {
            logger.error("Playwright process failed (code \((error as NSError).code))")
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: error.localizedDescription)
        }
    }

    // MARK: - Process

    private func runProcess(pythonPath: String, scriptPath: String, input: Data) async throws -> Data {
        let result = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: pythonPath),
            arguments: [scriptPath],
            standardInput: input,
            // A headed browser is intentionally user-controlled, but an
            // orphaned helper must not keep the app waiting forever.
            timeout: 15 * 60
        )
        if result.timedOut {
            throw PlaywrightError.processFailed("Browser helper timed out after 15 minutes")
        }
        if result.terminationStatus == 0 || !result.stdout.isEmpty {
            return result.stdout
        }
        let stderrStr = String(data: result.stderr, encoding: .utf8) ?? ""
        throw PlaywrightError.processFailed(
            stderrStr.isEmpty ? "Process exited with code \(result.terminationStatus)" : stderrStr
        )
    }

    // MARK: - Parse

    private func parseOutput(_ data: Data) -> Result {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            logger.error("Failed to parse Playwright output (\(data.count) bytes)")
            return Result(status: "error", filledCount: 0, filledFields: [], skippedFields: [], submitted: false, observedURL: nil,
                          error: "Invalid JSON from auto_apply.py")
        }

        return Result(
            status: json["status"] as? String ?? "error",
            filledCount: json["filled_count"] as? Int ?? 0,
            filledFields: json["filled_fields"] as? [String] ?? [],
            skippedFields: json["skipped_fields"] as? [String] ?? [],
            submitted: json["submitted"] as? Bool ?? false,
            observedURL: json["observed_url"] as? String,
            error: json["error"] as? String
        )
    }

    // MARK: - Python Discovery

    private func findPython() async -> String? {
        // Reuse JobSpy's cached path
        let savedPath = UserDefaults.standard.string(forKey: "python3_path") ?? ""
        if !savedPath.isEmpty,
           FileManager.default.fileExists(atPath: savedPath),
           await hasPlaywright(pythonPath: savedPath) {
            return savedPath
        }
        let candidates = [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ]
        for path in candidates {
            if FileManager.default.fileExists(atPath: path), await hasPlaywright(pythonPath: path) {
                UserDefaults.standard.set(path, forKey: "python3_path")
                return path
            }
        }
        return nil
    }

    private func findScript() -> String? {
        if let bundled = Bundle.main.path(forResource: "auto_apply", ofType: "py") {
            return bundled
        }
        let execDir = Bundle.main.bundlePath
        let candidates = [
            "\(execDir)/Contents/Resources/Landit_Landit.bundle/auto_apply.py",
            "\(execDir)/Contents/Resources/auto_apply.py",
        ]
        for path in candidates {
            if FileManager.default.fileExists(atPath: path) {
                return path
            }
        }
        return nil
    }

    private func hasPlaywright(pythonPath: String) async -> Bool {
        do {
            let result = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: pythonPath),
                arguments: ["-c", "from playwright.sync_api import sync_playwright"],
                timeout: 15
            )
            return !result.timedOut && result.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// Check if Playwright + Chromium are available
    static func isAvailable() async -> (available: Bool, message: String) {
        let runner = PlaywrightApplyRunner()
        guard await runner.findPython() != nil else {
            return (false, "Python 3 not found")
        }
        return (true, "Ready")
    }
}

enum PlaywrightError: Error, LocalizedError {
    case processFailed(String)

    var errorDescription: String? {
        switch self {
        case .processFailed(let msg): return "Playwright failed: \(msg)"
        }
    }
}
