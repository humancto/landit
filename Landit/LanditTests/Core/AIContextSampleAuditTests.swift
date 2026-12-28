import Foundation
import Testing
@testable import Landit

/// Keeps the set of AI call sites closed and reviewed (KIN-18).
///
/// Every place that hands data to an AI provider must carry a reviewed
/// classification. Implicit-context prompts (Career Coach, background
/// scoring) must read stores with `includeSample: false`, either through a
/// helper that owns those reads or in the file itself. The behavioural
/// tests (CareerCoachContextTests, OfferComparisonPromptTests,
/// ContextGraphExportTests, SampleDataReadFilterTests) are the real
/// guarantee; this test makes sure a new AI call site cannot appear without
/// someone deciding how it treats sample rows.
enum AIAuditScanner {
    static let entryPoints = [
        "AIClientFactory.client(", "AIClientFactory.make(", "GeminiLiveClient(", "OpenAIClient(", "AnthropicClient(",
        "GroqClient(", "GeminiClient(", "OllamaClient(", "LMStudioClient(",
    ]

    static var sourceRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Core
            .deletingLastPathComponent()  // LanditTests
            .deletingLastPathComponent()  // package
            .appendingPathComponent("Landit", isDirectory: true)
    }

    /// Collapses newlines and runs of whitespace, and joins chained member
    /// access split across lines, so multi-line calls match.
    static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: " .", with: ".")
    }

    static func read(_ relativePath: String) throws -> String {
        normalize(try String(contentsOf: sourceRoot.appendingPathComponent(relativePath), encoding: .utf8))
    }

    struct Site: Hashable, CustomStringConvertible {
        let file: String
        let symbol: String
        var description: String { "\(file) :: \(symbol)" }
    }

    /// AI entry points outside Core/AI (the factory and clients themselves).
    static func callSites() throws -> Set<Site> {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: sourceRoot, includingPropertiesForKeys: nil) else { return [] }
        var sites = Set<Site>()
        let rootPath = sourceRoot.standardizedFileURL.path + "/"
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let relative = url.standardizedFileURL.path.replacingOccurrences(of: rootPath, with: "")
            if relative.hasPrefix("Core/AI/") { continue }
            let text = normalize(try String(contentsOf: url, encoding: .utf8))
            for symbol in symbols(callingEntryPointsIn: text) {
                sites.insert(Site(file: relative, symbol: symbol))
            }
        }
        return sites
    }

    /// Enclosing symbol of each entry-point call: the nearest preceding
    /// `func name`, `init` or `var name: some View`.
    static func symbols(callingEntryPointsIn text: String) -> [String] {
        let declaration = try! NSRegularExpression(
            pattern: #"\bfunc ([A-Za-z_]\w*)|\b(init) ?[(<?]|\bvar ([A-Za-z_]\w*) ?: ?some View"#
        )
        let ns = text as NSString
        var result: [String] = []
        for entry in entryPoints {
            var searchRange = NSRange(location: 0, length: ns.length)
            while true {
                let found = ns.range(of: entry, options: [], range: searchRange)
                guard found.location != NSNotFound else { break }
                searchRange = NSRange(location: found.location + 1, length: ns.length - found.location - 1)
                // Skip declarations such as `class GeminiLiveClient(` or `MyGeminiClient(`.
                if found.location > 0 {
                    let previous = ns.substring(with: NSRange(location: found.location - 1, length: 1))
                    if previous.rangeOfCharacter(from: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))) != nil {
                        continue
                    }
                    let before = ns.substring(to: found.location)
                    if ["class ", "struct ", "actor ", "enum ", "extension "].contains(where: before.hasSuffix) {
                        continue
                    }
                }
                let head = NSRange(location: 0, length: found.location)
                guard let match = declaration.matches(in: text, range: head).last else {
                    result.append("<top level>")
                    continue
                }
                for group in 1...3 where match.range(at: group).location != NSNotFound {
                    result.append(ns.substring(with: match.range(at: group)))
                    break
                }
            }
        }
        return result
    }

    /// Store reads (`<x>Store.fetchAll(`, `.count(`, `.averageScore(`) and
    /// whether each one passes `includeSample: false` inside its own
    /// parentheses. Expects normalized text.
    static func storeReads(in text: String) -> [(call: String, filtered: Bool)] {
        let pattern = try! NSRegularExpression(pattern: #"\b\w*[sS]tore\.(?:fetchAll|count|averageScore)\("#)
        let ns = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            let open = match.range.location + match.range.length - 1
            var depth = 0
            var end = ns.length
            for index in open..<ns.length {
                let ch = ns.character(at: index)
                if ch == 40 { depth += 1 }            // (
                if ch == 41 {                          // )
                    depth -= 1
                    if depth == 0 { end = index + 1; break }
                }
            }
            let call = ns.substring(with: NSRange(location: match.range.location, length: end - match.range.location))
            return (call, call.contains("includeSample: false"))
        }
    }
}

enum AISiteClassification: Equatable {
    /// Implicit context built by a helper that owns every store read.
    case viaHelper(call: String, helperFile: String)
    /// Implicit context whose store reads live in the call-site file itself.
    case filteredReads
    /// An explicit user action on one specific record (sample or not).
    case userSelectedRecord
    /// Only user-typed input, a user-chosen file, the profile or the resume.
    case noStoreReads
}

@Suite("AI context sample-data audit")
struct AIContextSampleAuditTests {
    private static let careerCoach = AISiteClassification.viaHelper(
        call: "CareerCoachContext.load(",
        helperFile: "Interview/Views/CareerCoachContext.swift"
    )

    static let allowlist: [AIAuditScanner.Site: AISiteClassification] = [
        .init(file: "Core/Background/BackgroundScheduler.swift", symbol: "run"): .filteredReads,
        .init(file: "Discovery/Views/ScoringConfigView.swift", symbol: "scoreUnscoredJobs"): .filteredReads,
        .init(file: "Interview/Views/CareerCoachView.swift", symbol: "body"): careerCoach,
        .init(file: "Interview/Views/CareerCoachView.swift", symbol: "startVoiceSession"): careerCoach,
        .init(file: "Prepare/CoverLetter/CoverLetterViewModel.swift", symbol: "generate"): .userSelectedRecord,
        .init(file: "Prepare/CoverLetter/CoverLetterViewModel.swift", symbol: "scoreCoverLetter"): .userSelectedRecord,
        .init(file: "Tracker/Pipeline/FollowUpDraftService.swift", symbol: "generate"): .userSelectedRecord,
        .init(file: "Interview/Recording/SessionAnalyzer.swift", symbol: "analyze"): .userSelectedRecord,
        .init(file: "Interview/Recording/VideoLibrary/VideoLibraryViewModel.swift", symbol: "analyzeRecording"): .userSelectedRecord,
        .init(file: "Interview/Views/InterviewSetupView.swift", symbol: "start"): .userSelectedRecord,
        .init(file: "Interview/Views/LiveInterviewViewModel.swift", symbol: "endSession"): .noStoreReads,
        .init(file: "Interview/Views/LiveInterviewViewModel.swift", symbol: "init"): .noStoreReads,
        .init(file: "Prepare/LinkedInView.swift", symbol: "analyze"): .noStoreReads,
        .init(file: "Prepare/ResumeView.swift", symbol: "analyzeResume"): .noStoreReads,
        .init(file: "Prepare/ResumeView.swift", symbol: "compareToJob"): .noStoreReads,
        .init(file: "Prepare/ContractScannerView.swift", symbol: "analyze"): .noStoreReads,
        .init(file: "Onboarding/OnboardingViewModel.swift", symbol: "makeCloudClient"): .noStoreReads,
        // Onboarding warm-up interview (KIN-19): the user's typed answers plus the profile.
        .init(file: "Onboarding/FirstInterview/FirstInterviewProviderSources.swift", symbol: "makeLocalClient"): .noStoreReads,
        .init(file: "Onboarding/FirstInterview/FirstInterviewProviderSources.swift", symbol: "make"): .noStoreReads,
        // Offer-letter import: the user picks a file; no store reads feed it.
        .init(file: "Tracker/Views/OffersView.swift", symbol: "extractAndSaveOffer"): .noStoreReads,
        .init(file: "Tracker/Views/OffersView.swift", symbol: "analyzeOffers"): .viaHelper(
            call: "OfferComparisonPrompt.compareSet(",
            helperFile: "Tracker/Offers/OfferComparisonPrompt.swift"
        ),
    ]

    @Test func everyAICallSiteIsClassified() throws {
        let sites = try AIAuditScanner.callSites()
        #expect(sites.count >= 10, "scanner found too few AI call sites; is the source root right?")
        for site in sites.sorted(by: { $0.description < $1.description }) {
            #expect(Self.allowlist[site] != nil, "Unclassified AI call site \(site). Decide how it treats sample rows (KIN-18).")
        }
        for site in Self.allowlist.keys.sorted(by: { $0.description < $1.description }) {
            #expect(sites.contains(site), "Stale allowlist entry \(site): no AI call there any more.")
        }
    }

    @Test func implicitContextReadsExcludeSample() throws {
        for (site, classification) in Self.allowlist {
            let file: String
            switch classification {
            case let .viaHelper(call, helperFile):
                #expect(try AIAuditScanner.read(site.file).contains(call), "\(site) must call \(call)")
                file = helperFile
            case .filteredReads:
                file = site.file
            default:
                continue
            }
            let reads = AIAuditScanner.storeReads(in: try AIAuditScanner.read(file))
            #expect(!reads.isEmpty, "\(file) has no store reads; the scan would be vacuous")
            for read in reads {
                #expect(read.filtered, "\(file): \(read.call) must pass includeSample: false")
            }
        }
    }

    @Test func offerComparisonHelperExcludesSample() throws {
        let reads = AIAuditScanner.storeReads(in: try AIAuditScanner.read("Tracker/Offers/OfferComparisonPrompt.swift"))
        #expect(!reads.isEmpty)
        #expect(reads.allSatisfy { $0.filtered })
    }

    @Test func contextGraphExportBuildsWithoutSample() throws {
        let text = try AIAuditScanner.read("ContextGraph/Export/ContextGraphViewModel.swift")
        #expect(text.contains("build(includeSample: false)"))
    }

    @Test func scannerSelfTest() {
        let good = AIAuditScanner.normalize("let x = try await store.fetchAll(\n    includeSample: false)")
        #expect(AIAuditScanner.storeReads(in: good).map(\.filtered) == [true])
        let bad = AIAuditScanner.normalize("let x = try await sessionStore.fetchAll(\n limit: 5)")
        #expect(AIAuditScanner.storeReads(in: bad).map(\.filtered) == [false])
        let nested = AIAuditScanner.normalize("appStore.count(status: f(.applied), includeSample: false)")
        #expect(AIAuditScanner.storeReads(in: nested).map(\.filtered) == [true])

        let code = AIAuditScanner.normalize("""
            final class X {
                func go() {
                    let c = AIClientFactory
                        .client(for: .x)
                }
                class GeminiClient(x) {}
            }
            """)
        // A chain split across lines still matches; the declaration does not.
        #expect(AIAuditScanner.symbols(callingEntryPointsIn: code) == ["go"])
        let oneLine = AIAuditScanner.normalize("func go() {\n let c = AIClientFactory.client(\n for: .x) }")
        #expect(AIAuditScanner.symbols(callingEntryPointsIn: oneLine) == ["go"])
        let direct = AIAuditScanner.normalize("func score() { let c = AIClientFactory.make(provider) }")
        #expect(AIAuditScanner.symbols(callingEntryPointsIn: direct) == ["score"])
    }
}
