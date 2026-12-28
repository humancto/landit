import AppKit
import Foundation
import Testing
@testable import Landit

// MARK: - Fixtures

enum ScorecardFixture {
    static let transcriptSentinel = "TRANSCRIPT_SENTINEL_9f3"
    static let summarySentinel = "SUMMARY_SENTINEL"

    static func session(
        id: String = "scorecard-1",
        date: String = "2026-10-11T18:30:00Z",
        difficulty: String = "senior",
        mode: String? = "audio_only",
        score: Int = 84,
        categories: String = """
        [{"category":"Technical","score":88,"feedback":"Solid"},\
        {"category":"Communication","score":79,"feedback":""},\
        {"category":"Problem Solving","score":91,"feedback":""},\
        {"category":"Cultural Fit","score":70,"feedback":""}]
        """,
        strengths: String = #"["Clear Staff-level trade-off reasoning"]"#,
        weaknesses: String = #"["Tie answers to Acme's payments platform"]"#
    ) -> InterviewSession {
        InterviewSession(
            id: id,
            date: date,
            durationSeconds: 1800,
            interviewType: "system_design",
            difficulty: difficulty,
            language: "English",
            overallScore: score,
            categoryScores: categories,
            strengths: strengths,
            weaknesses: weaknesses,
            suggestedAnswers: "[]",
            summary: summarySentinel,
            transcript: #"[{"role":"user","text":"\#(transcriptSentinel)","timestamp":0}]"#,
            jobDescription: "Staff Engineer at Acme Corp",
            resumeContext: "",
            aiProvider: "gemini",
            aiModel: "test",
            mode: mode
        )
    }

    static func model(hideRole: Bool = true, roleLabel: String? = "Staff Engineer · Acme Corp") -> ScorecardCardModel {
        .make(session: session(), roleLabel: roleLabel, hideRole: hideRole,
              timeZone: TimeZone(identifier: "UTC")!)
    }
}

// MARK: - Render

@MainActor
@Suite("Scorecard exporter", .serialized)
struct ScorecardExporterTests {
    @Test func exporterProducesPNGAt2400x1260() throws {
        let png = try ScorecardImageExporter.renderPNG(model: ScorecardFixture.model())
        #expect(Array(png.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.pixelsWide == 2400)
        #expect(rep.pixelsHigh == 1260)
    }
}

// MARK: - Render pixels, copy, share files

extension ScorecardExporterTests {
    /// Raw 8-bit samples of one pixel, normalised to 0...1. The PNG is tagged sRGB
    /// (asserted in the test), so these are sRGB values. `colorAt(x:y:)` is not used
    /// because it reports calibrated RGB, and converting that to sRGB shifts the values.
    private func srgb(_ rep: NSBitmapImageRep, x: Int, y: Int) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var pixel = [Int](repeating: 255, count: max(rep.samplesPerPixel, 4))
        rep.getPixel(&pixel, atX: x, y: y)
        let a = rep.hasAlpha ? CGFloat(pixel[3]) / 255 : 1
        return (CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255, a)
    }

    private func close(_ c: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat), hex: Int) -> Bool {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        return abs(c.r - r) <= 0.02 && abs(c.g - g) <= 0.02 && abs(c.b - b) <= 0.02
    }

    @Test func renderedCardIsOpaqueAndDark() throws {
        let png = try ScorecardImageExporter.renderPNG(model: ScorecardFixture.model())
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.bitsPerSample == 8)
        #expect(rep.colorSpace.cgColorSpace?.name == CGColorSpace.sRGB)

        // pt (4, 4): inside the 64 pt outer margin, which is solid Palette.bg.
        let corner = srgb(rep, x: 8, y: 8)
        #expect(corner.a == 1)
        #expect(close(corner, hex: 0x1C1C1E))

        // pt (84, 546): inside the panel's 40 pt inner padding near its bottom-left.
        let panel = srgb(rep, x: 168, y: 1092)
        #expect(panel.a == 1)
        #expect(close(panel, hex: 0x2C2C2E))
        #expect(!close(panel, hex: 0x1C1C1E))
    }

    @Test func copyWritesSinglePasteboardItemWithPNGAndTIFF() throws {
        let pb = NSPasteboard(name: .init("landit.test.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let png = try ScorecardImageExporter.renderPNG(model: ScorecardFixture.model())

        #expect(ScorecardImageExporter.copy(png, to: pb))
        let items = try #require(pb.pasteboardItems)
        #expect(items.count == 1)
        let types = items[0].types
        #expect(types.contains(.png))
        #expect(types.contains(.tiff))
        #expect(items[0].data(forType: .png) == png)
    }

    @Test func shareFilesDoNotCollideAndOldDirsArePruned() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LanditScorecardsTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let png = Data([0x89, 0x50, 0x4E, 0x47])

        let first = try ScorecardImageExporter.writeShareFile(png, suggestedName: "Landit-Scorecard-2026-10-11.png", root: root)
        let second = try ScorecardImageExporter.writeShareFile(png, suggestedName: "Landit-Scorecard-2026-10-11.png", root: root)
        #expect(first != second)
        #expect(first.lastPathComponent == "Landit-Scorecard-2026-10-11.png")
        #expect(fm.fileExists(atPath: first.path))
        #expect(fm.fileExists(atPath: second.path))

        let stale = root.appendingPathComponent("stale-dir", isDirectory: true)
        try fm.createDirectory(at: stale, withIntermediateDirectories: true)
        try fm.setAttributes([.creationDate: Date().addingTimeInterval(-2 * 60 * 60)], ofItemAtPath: stale.path)

        _ = try ScorecardImageExporter.writeShareFile(png, suggestedName: "x.png", root: root)
        #expect(!fm.fileExists(atPath: stale.path))
        #expect(fm.fileExists(atPath: first.path))
        #expect(fm.fileExists(atPath: second.path))
    }
}

// MARK: - Model privacy and content

/// Every String reachable from the model, including dimension names.
private func allStrings(_ value: Any) -> [String] {
    if let s = value as? String { return [s] }
    return Mirror(reflecting: value).children.flatMap { allStrings($0.value) }
}

@Suite("Scorecard card model")
struct ScorecardCardModelTests {
    private let utc = TimeZone(identifier: "UTC")!

    @Test func hiddenRoleModelContainsNoRoleOrCompany() {
        let hidden = ScorecardCardModel.make(
            session: ScorecardFixture.session(),
            roleLabel: "Staff Engineer · Acme Corp", hideRole: true, timeZone: utc
        )
        #expect(hidden.roleLine == nil)
        #expect(hidden.strength == nil)
        #expect(hidden.improvement == nil)
        let strings = allStrings(hidden)
        #expect(!strings.isEmpty)
        for s in strings {
            #expect(!s.contains("Acme"))
            #expect(!s.contains("Staff Engineer"))
            #expect(!s.contains("Staff-level"))
        }
        // Practice metadata is shown on purpose.
        #expect(hidden.difficulty == "Senior")
        #expect(hidden.modeLabel == "Voice")

        // Non-vacuity: the same walk finds the role and company when shown.
        let shown = ScorecardCardModel.make(
            session: ScorecardFixture.session(),
            roleLabel: "Staff Engineer · Acme Corp", hideRole: false, timeZone: utc
        )
        let shownText = allStrings(shown).joined(separator: "\n")
        #expect(shownText.contains("Acme"))
        #expect(shownText.contains("Staff Engineer"))
        #expect(shown.roleLine == "Staff Engineer · Acme Corp")

        // Difficulty is never hidden, even when it is "Staff".
        let staff = ScorecardCardModel.make(
            session: ScorecardFixture.session(difficulty: "staff"),
            roleLabel: nil, hideRole: true, timeZone: utc
        )
        #expect(staff.difficulty == "Staff")
    }

    @Test(arguments: [
        (nil as String?, nil as String?),
        ("text", "Text"),
        ("audio_only", "Voice"),
        ("audio_video", "Voice + video"),
    ])
    func headlineNeverSaysMock(mode: String?, label: String?) {
        let model = ScorecardCardModel.make(
            session: ScorecardFixture.session(mode: mode), roleLabel: nil, hideRole: true, timeZone: utc
        )
        #expect(model.headline == "System Design interview")
        #expect(!model.headline.lowercased().contains("mock"))
        #expect(model.modeLabel == label)
    }

    @Test func nonCanonicalCategoryNamesDropped() {
        let session = ScorecardFixture.session(categories: """
        [{"category":"Acme platform depth","score":95,"feedback":""},\
        {"category":"communication","score":70,"feedback":""}]
        """)
        let model = ScorecardCardModel.make(session: session, roleLabel: nil, hideRole: false, timeZone: utc)
        #expect(model.dimensions.map(\.name) == ["Communication"])
        #expect(!allStrings(model).contains { $0.contains("Acme platform") })
    }

    @Test(arguments: [true, false])
    func modelNeverContainsTranscriptOrSummary(hideRole: Bool) {
        let model = ScorecardCardModel.make(
            session: ScorecardFixture.session(), roleLabel: "Role", hideRole: hideRole, timeZone: utc
        )
        for s in allStrings(model) {
            #expect(!s.contains(ScorecardFixture.transcriptSentinel))
            #expect(!s.contains(ScorecardFixture.summarySentinel))
        }
    }

    @Test func dimensionsCappedAtThreeInPreferredOrder() {
        let session = ScorecardFixture.session(categories: """
        [{"category":"Cultural Fit","score":60,"feedback":""},\
        {"category":"Problem Solving","score":-5,"feedback":""},\
        {"category":"Communication","score":75,"feedback":""},\
        {"category":"Technical","score":140,"feedback":""}]
        """)
        let model = ScorecardCardModel.make(session: session, roleLabel: nil, hideRole: true, timeZone: utc)
        #expect(model.dimensions == [
            .init(name: "Technical", score: 100),
            .init(name: "Communication", score: 75),
            .init(name: "Problem Solving", score: 0),
        ])
    }

    // MARK: Shareability

    private func fallbackSession(technicalFeedback: String, strengths: String = #"["Completed the interview"]"#) -> InterviewSession {
        ScorecardFixture.session(
            score: 50,
            categories: """
            [{"category":"Technical","score":50,"feedback":"\(technicalFeedback)"},\
            {"category":"Communication","score":50,"feedback":""},\
            {"category":"Problem Solving","score":50,"feedback":""},\
            {"category":"Cultural Fit","score":50,"feedback":""}]
            """,
            strengths: strengths,
            weaknesses: "[]"
        )
    }

    /// `isShareable(session)` and `make(...).isShareable` agree for every toggle/role combination.
    private func expectShareable(_ session: InterviewSession, _ expected: Bool) {
        #expect(ScorecardCardModel.isShareable(session) == expected)
        for hide in [true, false] {
            for role in [nil, "Staff Engineer · Acme Corp"] as [String?] {
                let model = ScorecardCardModel.make(session: session, roleLabel: role, hideRole: hide, timeZone: utc)
                #expect(model.isShareable == expected)
            }
        }
    }

    @Test func placeholderSessionIsNotShareable() {
        expectShareable(ScorecardFixture.session(score: 0, categories: "[]"), false)
    }

    @Test func placeholderWithOnlyNonCanonicalCategoriesIsShareable() {
        let session = ScorecardFixture.session(
            score: 0, categories: #"[{"category":"Acme depth","score":0,"feedback":""}]"#
        )
        expectShareable(session, true)
    }

    @Test func feedbackFallbackSessionIsNotShareable() {
        expectShareable(fallbackSession(technicalFeedback: FeedbackGenerator.fallbackFeedbackMarker), false)
    }

    @Test func rewordedFallbackStillNotShareable() {
        expectShareable(fallbackSession(technicalFeedback: "Some older canned text"), false)
    }

    @Test func realFiftyWithDifferentStrengthIsShareable() {
        expectShareable(fallbackSession(technicalFeedback: "Fine", strengths: #"["Good pacing"]"#), true)
    }

    // MARK: Dates, notes, keys, clamping

    @Test @MainActor func fileNameAndCardDateAgree() throws {
        let la = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let model = ScorecardCardModel.make(
            session: ScorecardFixture.session(date: "2026-10-12T03:30:00Z"),
            roleLabel: "Staff Engineer · Acme Corp", hideRole: false, timeZone: la
        )
        #expect(model.dateText == "Oct 11, 2026")
        let name = ScorecardImageExporter.suggestedFileName(for: model)
        #expect(name == "Landit-Scorecard-2026-10-11.png")
        #expect(!name.contains("Acme"))
        #expect(!name.contains("Staff"))
    }

    @Test func fractionalSecondsAndUnparseableDates() {
        let fractional = ScorecardCardModel.make(
            session: ScorecardFixture.session(date: "2026-10-11T18:30:00.123Z"),
            roleLabel: nil, hideRole: true, timeZone: utc
        )
        #expect(fractional.dateText == "Oct 11, 2026")
        #expect(fractional.fileDateStamp == "2026-10-11")

        let junk = ScorecardCardModel.make(
            session: ScorecardFixture.session(date: "2026-10-11 garbage"),
            roleLabel: nil, hideRole: true, timeZone: utc
        )
        #expect(junk.dateText == "2026-10-11")
        #expect(junk.fileDateStamp == "2026-10-11")
    }

    @Test func strengthTruncatedTo140() throws {
        let long = String(repeating: "word  \n", count: 60)
        let model = ScorecardCardModel.make(
            session: ScorecardFixture.session(strengths: "[\"\", \"\(long.replacingOccurrences(of: "\n", with: "\\n"))\"]"),
            roleLabel: nil, hideRole: false, timeZone: utc
        )
        let strength = try #require(model.strength)
        #expect(strength.count == 140)
        #expect(strength.hasSuffix("\u{2026}"))
        #expect(!strength.contains("  "))
        #expect(!strength.contains("\n"))
    }

    @Test func modelKeyChangesWhenSessionContentChanges() {
        let placeholder = ScorecardFixture.session(id: "same", score: 0, categories: "[]", strengths: "[]", weaknesses: "[]")
        let final = ScorecardFixture.session(id: "same")
        let a = ScorecardCardModel.make(session: placeholder, roleLabel: nil, hideRole: true, timeZone: utc)
        let b = ScorecardCardModel.make(session: final, roleLabel: nil, hideRole: true, timeZone: utc)
        #expect(a != b)
    }

    @Test func cardClampsOutOfRangeScore() {
        let model = ScorecardCardModel.make(
            session: ScorecardFixture.session(score: 105), roleLabel: nil, hideRole: true, timeZone: utc
        )
        #expect(model.overallScore == 100)
        #expect(model.grade == "A")
        #expect(ScoreGrade.letter(105) == "F")
    }
}
