import Foundation
import Testing
@testable import Landit

// Fake credentials are assembled at runtime so secret scanners never see a
// key-shaped literal in the repository.
private enum FakeSecrets {
    static let openAI = "sk-" + "proj-" + "FAKEfake0123456789abcdefFAKE0123"
    static let anthropic = "sk-" + "ant-api03-" + "FAKEfake0123456789abcdefFAKE"
    static let google = "AI" + "za" + "SyFAKEfake0123456789abcdefFAKE012"
    static let groq = "gsk" + "_" + "FAKEfake0123456789abcdefFAKE"
    static let bearer = "eyJhbGciOiJI" + "UzI1NiJ9.fakepayload.fakesig"
    static let hex = String(repeating: "a1b2c3d4", count: 5)
    static let base64 = "QUJDREVGR0hJSktMTU5PUFFSU1RVVldY" + "WVo0MTIzNDU2Nzg5"
    static let all = [openAI, anthropic, google, groq, bearer, hex, base64]
}

private let fakeHome = "/Users/janedoe"

// MARK: - Redactor

@Suite struct DiagnosticsRedactorTests {
    @Test func redactsEveryKeyShape() {
        let fixture = """
        OpenAI key=\(FakeSecrets.openAI) loaded
        Anthropic: \(FakeSecrets.anthropic)
        Gemini request ?key=\(FakeSecrets.google)&alt=json
        Gemini bare \(FakeSecrets.google)
        Groq \(FakeSecrets.groq)
        Authorization: Bearer \(FakeSecrets.bearer)
        session=\(FakeSecrets.hex)
        blob \(FakeSecrets.base64)
        """
        let redacted = DiagnosticsRedactor.redact(fixture, homeDirectory: fakeHome)
        for secret in FakeSecrets.all {
            #expect(!redacted.contains(secret), "leaked \(secret.prefix(6))")
        }
        #expect(!redacted.contains("FAKEfake"))
        #expect(redacted.contains("Bearer [REDACTED]"))
        #expect(redacted.contains("[REDACTED_KEY]"))
    }

    @Test func redactsShortHeaderValuesAndServiceTokens() {
        let value = "syntheticValue"
        let samples = [
            "X-API-Key: \(value)", "x-api-key: \(value)", "Authorization: Basic \(value)",
            "Cookie: a=first; session=\(value)", "Set-Cookie: session=\(value); HttpOnly",
            "client_secret=\(value)", "{\"refresh_token\":\"\(value)\"}",
            "phc_" + value, "phx_" + value, "sb_secret_" + value,
            "sb_publishable_" + value, "github_pat_" + value
        ]
        for sample in samples {
            #expect(!DiagnosticsRedactor.redact(sample).contains(value))
        }
    }

    @Test func redactsEntireQuotedValuesAndNonBearerHeaders() {
        let marker = "sensitiveTail"
        for sample in [
            #"{"password":"first, second & \#(marker)"}"#,
            #"{"refresh_token":"first\"part \#(marker)"}"#,
            #"{"Authorization":"Token \#(marker)"}"#,
            #"{"Cookie":"sid=first; other=\#(marker)"}"#,
            #"{"app_id":"\#(marker)","app_key":"short"}"#,
            "Authorization: Token \(marker)",
            "Proxy-Authorization: Digest username=\"first\", response=\"\(marker)\"",
            "x-goog-api-key: prefix, \(marker)",
            "https://jobs.invalid/?api_key=short,\(marker)&what=swift"
        ] {
            let cleaned = DiagnosticsRedactor.redact(sample + "\nNext event")
            #expect(!cleaned.contains(marker))
            #expect(cleaned.contains("Next event"))
        }
    }

    @Test func redactsAdzunaCredentialQueryParameters() {
        let fixtureKey = "sample-credential"
        let url = "https://api.adzuna.com/v1/api/jobs/us/search/1?app_id=1a2b3c4d&app_key=\(fixtureKey)&what=swift"
        let redacted = DiagnosticsRedactor.redact(url, homeDirectory: fakeHome)
        #expect(!redacted.contains("1a2b3c4d"))
        #expect(!redacted.contains(fixtureKey))
        #expect(redacted.contains("what=swift"))
    }

    @Test func redactsEmailsAndHomePaths() {
        let fixture = """
        Saved resume for jane.doe+jobs@example.co.uk
        Opened /Users/janedoe/Library/Application Support/Landit/landit.sqlite
        Other path /Users/someoneelse/Documents/cv.pdf
        """
        let redacted = DiagnosticsRedactor.redact(fixture, homeDirectory: fakeHome)
        #expect(!redacted.contains("jane.doe"))
        #expect(!redacted.contains("janedoe"))
        #expect(!redacted.contains("someoneelse"))
        #expect(redacted.contains("[REDACTED_EMAIL]"))
        #expect(redacted.contains("~/Library/Application Support/Landit/landit.sqlite"))
    }

    @Test func keepsOrdinaryDiagnosticsReadable() {
        let fixture = """
        Landit/Core/AI/AIProviderRouter.swift:123
        - 2026-10-11T10:15:30Z v2.4.0: EXC_BAD_ACCESS (SIGSEGV) KERN_INVALID_ADDRESS at 0x0000000000000010
        incident AB2BCBF1-C218-41B4-8B4A-6AD3E0609031
        frame $s6Landit16AIProviderRouterC7resolve7featureAA0B8ProviderO_tF
        DiscoveryPipelineConfigurationValidationFailed
        """
        let redacted = DiagnosticsRedactor.redact(fixture, homeDirectory: fakeHome)
        #expect(redacted == fixture)
    }
}

// MARK: - Crash report parser

private let landitIPSFixture = """
{"app_name":"Landit","timestamp":"2026-10-11 10:15:30.00 -0700","app_version":"2.4.0","slice_uuid":"4024db79-e4cb-3662-a094-fa65830e6823","build_version":"42","platform":1,"bundleID":"com.landit.app","share_with_app_devs":0,"is_first_party":0,"bug_type":"309","os_version":"macOS 26.3 (25D5101c)","roots_installed":0,"incident_id":"AB2BCBF1-C218-41B4-8B4A-6AD3E0609031","name":"Landit"}
{
  "uptime" : 1100000,
  "procName" : "Landit",
  "procPath" : "/Users/janedoe/Applications/Landit.app/Contents/MacOS/Landit",
  "bundleInfo" : {"CFBundleShortVersionString":"2.4.0","CFBundleVersion":"42","CFBundleIdentifier":"com.landit.app"},
  "captureTime" : "2026-10-11 10:15:30.1234 -0700",
  "exception" : {"codes":"0x0000000000000001, 0x0000000000000010","rawCodes":[1,16],"type":"EXC_BAD_ACCESS","signal":"SIGSEGV","subtype":"KERN_INVALID_ADDRESS at 0x0000000000000010"},
  "termination" : {"flags":0,"code":11,"namespace":"SIGNAL","indicator":"Segmentation fault: 11","byProc":"exc handler","byPid":123},
  "faultingThread" : 1,
  "threads" : [
    {"id":1,"frames":[{"imageOffset":100,"symbol":"mach_msg2_trap","imageIndex":1}]},
    {"triggered":true,"id":2,"frames":[
      {"imageOffset":29534,"symbol":"objc_msgSend","symbolLocation":10,"imageIndex":1},
      {"imageOffset":4242,"symbol":"AIProviderRouter.resolve(feature:)","symbolLocation":44,"imageIndex":0}
    ]}
  ],
  "usedImages" : [
    {"source":"P","arch":"arm64","base":4294967296,"size":1000,"name":"Landit","path":"/Users/janedoe/Applications/Landit.app/Contents/MacOS/Landit"},
    {"source":"P","arch":"arm64","base":8662036480,"size":647168,"name":"libobjc.A.dylib","path":"/usr/lib/libobjc.A.dylib"}
  ]
}
"""

private func otherAppIPS(bundleID: String) -> String {
    #"{"app_name":"Other","timestamp":"2026-10-11 09:00:00.00 -0700","bundleID":"\#(bundleID)","name":"Other"}"#
        + "\n" + #"{"procName":"Other","exception":{"type":"EXC_CRASH","signal":"SIGABRT"}}"#
}

@Suite struct CrashReportParserTests {
    @Test func parsesHeaderAndBodyFromIPSFixture() throws {
        let summary = try #require(CrashReportParser.parse(contents: landitIPSFixture, fileName: "Landit-2026-10-11-101530.ips"))
        #expect(summary.bundleID == "com.landit.app")
        #expect(summary.processName == "Landit")
        #expect(summary.appVersion == "2.4.0")
        #expect(summary.exceptionType == "EXC_BAD_ACCESS")
        #expect(summary.signal == "SIGSEGV")
        #expect(summary.subtype == "KERN_INVALID_ADDRESS at 0x0000000000000010")
        #expect(summary.terminationReason == "Segmentation fault: 11")
        // Prefers the app's own frame over the top system frame.
        #expect(summary.faultingFrame == "Landit: AIProviderRouter.resolve(feature:)")
        #expect(summary.exceptionSummary
            == "EXC_BAD_ACCESS (SIGSEGV) KERN_INVALID_ADDRESS at 0x0000000000000010 in Landit: AIProviderRouter.resolve(feature:)")

        let expected = try #require(CrashReportParser.parseTimestamp("2026-10-11 10:15:30.00 -0700"))
        #expect(summary.date == expected)
        #expect(expected.timeIntervalSince1970 == 1_791_738_930)
    }

    @Test func headerOnlyReportFallsBackToFileDate() throws {
        let header = #"{"app_name":"Landit","bundleID":"com.landit.app","name":"Landit"}"#
        let fallback = Date(timeIntervalSince1970: 1_000)
        let summary = try #require(CrashReportParser.parse(contents: header, fileName: "Landit-x.ips", fallbackDate: fallback))
        #expect(summary.date == fallback)
        #expect(summary.exceptionSummary == "Unknown exception")
    }

    @Test func rejectsNonJSON() {
        #expect(CrashReportParser.parse(contents: "Process: Landit\nnot json", fileName: "x.ips") == nil)
    }

    @Test func recentReportsKeepsNewestFiveForBundle() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("LanditTests-Crash-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        for index in 0..<7 {
            let url = dir.appendingPathComponent("Landit-2026-10-1\(index).ips")
            try landitIPSFixture.write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1_000 + index))], ofItemAtPath: url.path)
        }
        // A Landit-named file from a different bundle, another app, and junk.
        let impostor = dir.appendingPathComponent("Landit-impostor.ips")
        try otherAppIPS(bundleID: "com.example.other").write(to: impostor, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 9_999)], ofItemAtPath: impostor.path)
        try otherAppIPS(bundleID: "com.landit.app").write(
            to: dir.appendingPathComponent("redis-server-1.ips"), atomically: true, encoding: .utf8)
        try "garbage".write(to: dir.appendingPathComponent("Landit-garbage.ips"), atomically: true, encoding: .utf8)

        let reports = CrashReportParser.recentReports(in: dir)
        #expect(reports.count == 5)
        #expect(reports.map(\.fileName) == (2...6).reversed().map { "Landit-2026-10-1\($0).ips" })
        #expect(reports.allSatisfy { $0.bundleID == "com.landit.app" })
    }

    @Test func unbundledDevBinaryReportIsIncluded() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("LanditTests-Crash-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let ips = #"{"app_name":"Landit","timestamp":"2026-10-11 09:00:00.00 -0700","name":"Landit"}"#
            + "\n" + #"{"procName":"Landit","exception":{"type":"EXC_CRASH","signal":"SIGABRT"}}"#
        try ips.write(to: dir.appendingPathComponent("Landit-dev.ips"), atomically: true, encoding: .utf8)
        let reports = CrashReportParser.recentReports(in: dir)
        #expect(reports.map(\.exceptionSummary) == ["EXC_CRASH (SIGABRT)"])
    }

    @Test func missingDirectoryYieldsNoReports() {
        let dir = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        #expect(CrashReportParser.recentReports(in: dir).isEmpty)
    }
}

// MARK: - Collector

@Suite struct DiagnosticsCollectorTests {
    private func collector(crashDir: URL, logs: [String]) -> DiagnosticsCollector {
        DiagnosticsCollector(
            appVersion: "2.4.0", appBuild: "42", osVersion: "Version 26.3 (Build 25D5101c)",
            crashDirectory: crashDir,
            readLogLines: { limit in Array(logs.suffix(limit)) },
            now: { Date(timeIntervalSince1970: 1_791_738_930) }
        )
    }

    @Test func providerNamesComeFromMetadataNotKeychain() throws {
        let suite = "LanditTests.Diagnostics.providers"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        // A real-looking key sits in a keychain; only metadata marks OpenAI configured.
        let keychain = MockKeychainService()
        try keychain.setAPIKey(FakeSecrets.openAI, for: .openai)
        try keychain.setAPIKey(FakeSecrets.anthropic, for: .anthropic)
        KeychainService.setProviderConfigured(.openai, configured: true, defaults: defaults)

        let names = DiagnosticsCollector.providerNames(defaults: defaults, localProvidersInUse: [.ollama])
        #expect(names == [AIProvider.openai.displayName, AIProvider.ollama.displayName])

        let report = collector(crashDir: URL(fileURLWithPath: "/nonexistent"), logs: [])
            .collect(providers: names)
        let text = report.redactedText(homeDirectory: fakeHome)
        #expect(text.contains("AI providers: \(AIProvider.openai.displayName), \(AIProvider.ollama.displayName)"))
        #expect(!text.contains(AIProvider.anthropic.displayName))
        for secret in FakeSecrets.all { #expect(!text.contains(secret)) }
    }

    @Test func reportIncludesCrashesAndCapsLogLines() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("LanditTests-Diag-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        try landitIPSFixture.write(to: dir.appendingPathComponent("Landit-1.ips"), atomically: true, encoding: .utf8)

        let logs = (1...250).map { "10:00:00.000 [ai] info: line \($0)" }
        let report = collector(crashDir: dir, logs: logs).collect(providers: [])
        #expect(report.logLines.count == 200)
        #expect(report.logLines.first == "10:00:00.000 [ai] info: line 51")
        #expect(report.crashReports.count == 1)

        let text = report.redactedText(homeDirectory: fakeHome)
        #expect(text.contains("App: 2.4.0 (42)"))
        #expect(text.contains("AI providers: none configured"))
        #expect(text.contains("EXC_BAD_ACCESS (SIGSEGV)"))
        #expect(text.contains("[Landit-1.ips]"))
        #expect(text.contains("line 250"))
    }

    @Test func secretsInLogLinesAreRedactedInCopiedBlock() {
        let logs = [
            "10:00:00.000 [network] error: GET https://generativelanguage.googleapis.com/v1/models?key=\(FakeSecrets.google)",
            "10:00:01.000 [ai] info: Authorization: Bearer \(FakeSecrets.bearer)",
            "10:00:02.000 [profile] info: email jane@example.com saved to /Users/janedoe/Documents",
            "10:00:03.000 [ai] error: invalid key \(FakeSecrets.openAI)",
        ]
        let text = collector(crashDir: URL(fileURLWithPath: "/nonexistent"), logs: logs)
            .collect(providers: []).redactedText(homeDirectory: fakeHome)
        for secret in FakeSecrets.all { #expect(!text.contains(secret)) }
        #expect(!text.contains("jane@example.com"))
        #expect(!text.contains("janedoe"))
        #expect(text.contains("~/Documents"))
    }
}

// MARK: - Issue link

@Suite struct DiagnosticsIssueLinkTests {
    @Test func opensSupportDraft() throws {
        let url = try #require(DiagnosticsIssueLink.url)
        #expect(url.scheme == "mailto")
        #expect(url.path == "support@humancto.com")
    }

    @Test func sendsOnlyTheFixedSubject() throws {
        let url = try #require(DiagnosticsIssueLink.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.queryItems == [URLQueryItem(name: "subject", value: "Landit support")])
        #expect(components.fragment == nil)
    }

    @Test func supportDraftContainsNoReportOrLogText() throws {
        let url = try #require(DiagnosticsIssueLink.url)
        #expect(url.absoluteString == "mailto:support@humancto.com?subject=Landit%20support")
    }
}
