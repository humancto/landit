import Foundation

struct QueryExpander: Sendable {
    /// Maximum number of user-provided queries allowed
    static let maxUserQueries = 5

    /// Maximum total expanded queries to prevent API flooding
    static let maxExpandedQueries = 15

    /// Synonym groups — if a user query matches any term in a group, expand to all terms in that group.
    /// IMPORTANT: No single generic words like "developer", "engineer", "designer", "manager" —
    /// those match everything. All terms must be specific enough to filter meaningfully.
    static let synonymGroups: [[String]] = [
        ["software engineer", "software developer", "software eng"],
        ["frontend engineer", "frontend developer", "front-end engineer", "front-end developer", "ui engineer"],
        ["backend engineer", "backend developer", "back-end engineer", "back-end developer", "server engineer"],
        ["fullstack engineer", "fullstack developer", "full-stack engineer", "full-stack developer", "full stack engineer"],
        ["data scientist", "data science", "ml engineer", "machine learning engineer"],
        ["data engineer", "data engineering", "etl engineer", "data platform engineer"],
        ["devops engineer", "sre", "site reliability engineer", "platform engineer", "infrastructure engineer"],
        ["product manager", "product lead"],
        ["engineering manager", "engineering director", "director of engineering", "vp engineering", "vp of engineering", "head of engineering"],
        ["ios engineer", "ios developer", "swift developer", "mobile engineer"],
        ["android engineer", "android developer", "kotlin developer"],
        ["ux designer", "ui designer", "product designer", "ux/ui designer"],
        ["security engineer", "cybersecurity engineer", "infosec engineer", "application security engineer"],
        ["qa engineer", "quality assurance engineer", "test engineer", "sdet"],
        ["cloud engineer", "aws engineer", "gcp engineer", "azure engineer"],
    ]

    /// Expand user queries using synonym groups.
    /// Original queries always come first, then expansions up to maxExpandedQueries.
    static func expand(_ queries: [String]) -> [String] {
        // Enforce user query limit
        let capped = Array(queries.prefix(maxUserQueries))

        var result: [String] = []
        var seen = Set<String>()

        // Always include original queries first
        for q in capped {
            let normalized = normalize(q)
            if !normalized.isEmpty && !seen.contains(normalized) {
                result.append(q.trimmingCharacters(in: .whitespacesAndNewlines))
                seen.insert(normalized)
            }
        }

        // Now expand: for each original query, find matching synonym groups
        for q in capped {
            let normalized = normalize(q)
            for group in synonymGroups {
                let groupNormalized = group.map { normalize($0) }
                // Check if the user's query matches any term in this group (substring in either direction)
                let matches = groupNormalized.contains { term in
                    normalized.contains(term) || term.contains(normalized)
                }
                if matches {
                    for (i, term) in group.enumerated() {
                        let termNorm = groupNormalized[i]
                        if !seen.contains(termNorm) {
                            result.append(term)
                            seen.insert(termNorm)
                        }
                        if result.count >= maxExpandedQueries { break }
                    }
                }
                if result.count >= maxExpandedQueries { break }
            }
            if result.count >= maxExpandedQueries { break }
        }

        return result
    }

    /// Expand queries into roleKeywords — full phrases only, no individual word extraction.
    /// "Head of Engineering" → ["head of engineering", "engineering manager", "engineering director", ...]
    /// NOT individual words like "engineering" which would match everything.
    static func expandToKeywords(_ queries: [String]) -> [String] {
        let expanded = expand(queries)
        var keywords = Set<String>()
        for q in expanded {
            let norm = normalize(q)
            if !norm.isEmpty {
                keywords.insert(norm)
            }
        }
        return Array(keywords)
    }

    /// Normalize a string for comparison: lowercase, trim, collapse whitespace
    static func normalize(_ text: String) -> String {
        text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    /// Returns the number of queries that would result from expansion (for UI display)
    static func expansionCount(for queries: [String]) -> (original: Int, expanded: Int) {
        let capped = Array(queries.prefix(maxUserQueries))
        let expanded = expand(capped)
        return (capped.count, expanded.count)
    }

    // MARK: - Fuzzy Keyword Matching

    /// Check if any keyword matches the text, with typo tolerance.
    /// Uses exact substring first (fast path), then falls back to fuzzy word-level matching.
    static func matchesAnyKeyword(_ text: String, keywords: [String]) -> Bool {
        guard !keywords.isEmpty else { return true }
        let textLower = text.lowercased()

        // Fast path: exact substring match
        for keyword in keywords {
            if textLower.contains(keyword.lowercased()) { return true }
        }

        // Slow path: fuzzy match — split text into words, compare against keyword words
        let textWords = textLower.split(separator: " ").map(String.init)
        for keyword in keywords {
            let keywordWords = keyword.lowercased().split(separator: " ").map(String.init)
            if fuzzyPhraseMatch(keywordWords: keywordWords, textWords: textWords) {
                return true
            }
        }

        return false
    }

    /// Check if a keyword phrase fuzzy-matches somewhere in the text words.
    /// Each keyword word must match a text word within edit distance 2 (or 1 for short words).
    private static func fuzzyPhraseMatch(keywordWords: [String], textWords: [String]) -> Bool {
        guard !keywordWords.isEmpty else { return true }

        // For single-word keywords, just check if any text word is close
        if keywordWords.count == 1 {
            let kw = keywordWords[0]
            let maxDist = kw.count <= 4 ? 1 : 2
            return textWords.contains { levenshtein(kw, $0) <= maxDist }
        }

        // Multi-word: find a window in text where all keyword words match (in order, with gaps allowed)
        var kwIdx = 0
        for textWord in textWords {
            let kw = keywordWords[kwIdx]
            let maxDist = kw.count <= 4 ? 1 : 2
            if levenshtein(kw, textWord) <= maxDist {
                kwIdx += 1
                if kwIdx == keywordWords.count { return true }
            }
        }
        return false
    }

    /// Levenshtein edit distance between two strings
    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a)
        let b = Array(b)
        let m = a.count
        let n = b.count

        if m == 0 { return n }
        if n == 0 { return m }

        // Quick length check — if lengths differ by more than max allowed distance, skip
        if abs(m - n) > 3 { return abs(m - n) }

        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,      // deletion
                    curr[j - 1] + 1,   // insertion
                    prev[j - 1] + cost // substitution
                )
            }
            swap(&prev, &curr)
        }
        return prev[n]
    }
}
