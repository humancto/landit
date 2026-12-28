import Foundation
import Testing
@testable import Landit

private let sampleChangelog = """
# Changelog

Intro prose that is not a release.

## [Unreleased]

## [1.2.0] - 2026-09-01

### Added

- First feature.
- Second feature that
  wraps onto a continuation line.

### Fixed

* A starred bullet.

## [1.1.0] - 2026-08-01

- Bullet without a section header.

## 1.0.0 - 2026-07-01

### Removed

- Old thing.

[1.2.0]: https://example.com/compare/v1.1.0...v1.2.0
"""

@Test func releaseNotesParsesEveryReleaseInOrder() {
    let releases = ReleaseNotes.parseAll(changelog: sampleChangelog)
    #expect(releases.map(\.version) == ["Unreleased", "1.2.0", "1.1.0", "1.0.0"])
    #expect(releases[0].isEmpty)
    #expect(releases[1].date == "2026-09-01")
    #expect(releases[3].date == "2026-07-01")
}

@Test func releaseNotesParsesSectionsBulletsAndContinuations() throws {
    let notes = try #require(ReleaseNotes.notes(for: "1.2.0", in: sampleChangelog))
    #expect(notes.sections == [
        ReleaseNotes.Section(title: "Added", items: [
            "First feature.",
            "Second feature that wraps onto a continuation line.",
        ]),
        ReleaseNotes.Section(title: "Fixed", items: ["A starred bullet."]),
    ])
}

@Test func releaseNotesKeepsBulletsWithoutSectionHeader() throws {
    let notes = try #require(ReleaseNotes.notes(for: "1.1.0", in: sampleChangelog))
    #expect(notes.sections == [ReleaseNotes.Section(title: "", items: ["Bullet without a section header."])])
}

@Test func releaseNotesIgnoresLinkReferenceDefinitions() throws {
    let notes = try #require(ReleaseNotes.notes(for: "1.0.0", in: sampleChangelog))
    #expect(notes.sections == [ReleaseNotes.Section(title: "Removed", items: ["Old thing."])])
}

@Test func releaseNotesReturnsNilForMissingVersionOrMalformedInput() {
    #expect(ReleaseNotes.notes(for: "9.9.9", in: sampleChangelog) == nil)
    #expect(ReleaseNotes.parseAll(changelog: "") == [])
    #expect(ReleaseNotes.parseAll(changelog: "- orphan bullet\n### Section\n- another") == [])
}

/// The bundled constant must stay a verbatim copy of the newest CHANGELOG entry.
@Test func bundledReleaseNotesMatchNewestChangelogEntry() throws {
    let changelogURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // WhatsNew
        .deletingLastPathComponent() // LanditTests
        .deletingLastPathComponent() // Landit (package)
        .deletingLastPathComponent() // repository root
        .appendingPathComponent("CHANGELOG.md")
    let changelog = try String(contentsOf: changelogURL, encoding: .utf8)
    let newest = try #require(
        ReleaseNotes.parseAll(changelog: changelog).first { $0.version.lowercased() != "unreleased" }
    )
    let bundled = try #require(BundledReleaseNotes.current)
    #expect(bundled == newest)
    #expect(!bundled.isEmpty)
}
