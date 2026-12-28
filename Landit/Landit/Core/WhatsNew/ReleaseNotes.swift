import Foundation

/// One release's notes, parsed from a Keep a Changelog formatted document.
///
/// The parser understands the subset of Markdown used by `CHANGELOG.md`:
/// `## [version] - date` release headers, `### Section` headers, and `- ` or
/// `* ` bullets (indented continuation lines are folded into the previous
/// bullet). Link reference definitions and free prose are ignored.
struct ReleaseNotes: Equatable, Sendable {
    struct Section: Equatable, Sendable {
        let title: String
        let items: [String]
    }

    let version: String
    let date: String?
    let sections: [Section]

    var isEmpty: Bool { sections.allSatisfy { $0.items.isEmpty } }

    /// All release entries in document order (newest first in a well-formed changelog).
    static func parseAll(changelog: String) -> [ReleaseNotes] {
        var releases: [ReleaseNotes] = []
        var version: String?
        var date: String?
        var sections: [(title: String, items: [String])] = []

        func flush() {
            guard let currentVersion = version else { return }
            let built = sections
                .filter { !$0.items.isEmpty }
                .map { Section(title: $0.title, items: $0.items) }
            releases.append(ReleaseNotes(version: currentVersion, date: date, sections: built))
        }

        for rawLine in changelog.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("## ") {
                flush()
                (version, date) = parseReleaseHeader(String(line.dropFirst(3)))
                sections = []
                continue
            }
            guard version != nil else { continue }

            if line.hasPrefix("### ") {
                let title = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
                sections.append((title: title, items: []))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let item = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                guard !item.isEmpty else { continue }
                if sections.isEmpty { sections.append((title: "", items: [])) }
                sections[sections.count - 1].items.append(item)
            } else if !line.isEmpty,
                      rawLine.first == " " || rawLine.first == "\t",
                      let lastSection = sections.indices.last,
                      !sections[lastSection].items.isEmpty {
                let lastItem = sections[lastSection].items.count - 1
                sections[lastSection].items[lastItem] += " " + line
            }
        }
        flush()
        return releases
    }

    /// The entry for exactly `version`, or nil when the changelog has none.
    static func notes(for version: String, in changelog: String) -> ReleaseNotes? {
        parseAll(changelog: changelog).first { $0.version == version }
    }

    /// Parses `[2.3.3] - 2026-08-14`, `[2.3.3]`, or `2.3.3 - 2026-08-14`.
    private static func parseReleaseHeader(_ header: String) -> (String?, String?) {
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        var version: Substring
        var remainder: Substring
        if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
            version = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
            remainder = trimmed[trimmed.index(after: close)...]
        } else {
            let parts = trimmed.split(separator: " ", maxSplits: 1)
            version = parts.first ?? ""
            remainder = parts.count > 1 ? parts[1] : ""
        }
        version = version.trimmingCharacters(in: .whitespaces)[...]
        let date = remainder
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-– "))
        guard !version.isEmpty else { return (nil, nil) }
        return (String(version), date.isEmpty ? nil : date)
    }
}
