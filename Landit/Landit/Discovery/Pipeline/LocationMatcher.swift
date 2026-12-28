import Foundation

/// Smart location matcher for the discovery pipeline.
///
/// The previous filter used naive substring tokens — that dropped LinkedIn jobs
/// labeled "California, United States" or "Greater Los Angeles Area" when the
/// user searched "Los Angeles, CA". This matcher:
///
/// 1. Normalizes state abbreviations ↔ full names (CA ↔ California)
/// 2. Recognizes metro area phrasings ("Greater X Area", "X Metropolitan Area")
/// 3. Keeps jobs with unknown / state-only / country-only locations (permissive
///    by default — better to show a slightly off-location job than hide a good one)
/// 4. Only excludes jobs with a CLEAR conflicting metro (e.g. "New York, NY" when
///    user wants "Los Angeles, CA")
enum LocationMatcher {

    /// Returns true if the job's location is compatible with ANY of the user's target locations.
    /// Compatible means: same metro, same state, remote/hybrid, unknown, or country-wide.
    static func matches(jobLocation: String?, targets: [String]) -> Bool {
        guard let raw = jobLocation?.lowercased(),
              !raw.isEmpty,
              raw != "null" else {
            return true // unknown location — keep it
        }

        // Always keep remote/hybrid/anywhere postings
        if raw.contains("remote") || raw.contains("hybrid") || raw.contains("anywhere") ||
           raw.contains("work from home") || raw.contains("wfh") {
            return true
        }

        // Strip noise words that don't carry location info
        let cleaned = normalize(raw)

        // If the job says only "United States" / "USA" / a state name with nothing
        // more specific, treat it as compatible with any US target (permissive).
        if isUSWideOnly(cleaned) {
            return targets.contains { isUSTarget($0) }
        }

        // Does the job location mention a specific metro (i.e. something
        // beyond just "California" or "United States")? If it does, we must
        // match a target metro — falling through to a state-level match would
        // let "San Francisco, CA" through when the user wants Los Angeles.
        let jobHasSpecificMetro = hasSpecificMetro(cleaned)

        for target in targets {
            let targetCleaned = normalize(target.lowercased())
            if cleaned.contains(targetCleaned) || targetCleaned.contains(cleaned) {
                return true
            }
            // Match on metro tokens (excluding state suffix)
            let metroTokens = metroTokens(from: targetCleaned)
            for token in metroTokens {
                if token.count >= 3 && cleaned.contains(token) {
                    return true
                }
            }
            // State-level fallback ONLY when the job's location is state-only
            // (no specific metro). Otherwise a job in SF would match a target
            // in LA just because both resolve to CA.
            if !jobHasSpecificMetro,
               let targetState = inferState(from: targetCleaned),
               let jobState = inferState(from: cleaned),
               targetState == jobState {
                return true
            }
        }
        return false
    }

    /// Returns true if the (already-normalized) location string contains words
    /// beyond just a state name / abbrev / country identifier.
    private static func hasSpecificMetro(_ cleaned: String) -> Bool {
        let withoutCountry = cleaned
            .replacingOccurrences(of: "united states", with: "")
            .replacingOccurrences(of: "usa", with: "")
            .trimmingCharacters(in: .whitespaces)
        let words = withoutCountry.split(separator: " ").map(String.init)
        // Remove state words
        let nonStateWords = words.filter { w in
            stateAbbrevToName[w] == nil && stateNameToAbbrev[w] == nil
        }
        // Handle two-word state names like "new york" — if the remaining
        // words are exactly a state name, it's not a specific metro.
        let joined = nonStateWords.joined(separator: " ")
        if stateNameToAbbrev[joined] != nil { return false }
        return !nonStateWords.isEmpty
    }

    // MARK: - Normalization

    private static func normalize(_ s: String) -> String {
        var out = s
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
        // Collapse "greater X area" / "X metropolitan area" / "X metro area"
        for noise in ["greater ", " metropolitan area", " metro area", " area",
                      " county", " region", " bay area"] {
            out = out.replacingOccurrences(of: noise, with: " ")
        }
        // Collapse multi-space
        while out.contains("  ") {
            out = out.replacingOccurrences(of: "  ", with: " ")
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extract the non-state tokens from a normalized target.
    /// e.g. "los angeles ca" → ["los angeles", "los", "angeles"]
    private static func metroTokens(from s: String) -> [String] {
        // Remove trailing state abbreviation or name
        var stripped = s
        let words = s.split(separator: " ").map(String.init)
        if let last = words.last {
            if stateAbbrevToName[last] != nil || stateNameToAbbrev[last] != nil {
                stripped = words.dropLast().joined(separator: " ")
            }
        }
        // Handle "california united states" → drop state+country
        for removable in ["united states", "usa"] {
            stripped = stripped.replacingOccurrences(of: removable, with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        for name in stateNameToAbbrev.keys {
            if stripped.hasSuffix(" " + name) || stripped == name {
                stripped = stripped.replacingOccurrences(of: name, with: "")
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        var tokens = [stripped]
        tokens.append(contentsOf: stripped.split(separator: " ").map(String.init))
        return tokens.filter { !$0.isEmpty }
    }

    /// Returns the US state abbreviation inferred from a location string, if any.
    private static func inferState(from s: String) -> String? {
        let words = s.split(separator: " ").map(String.init)
        // Check each word as an abbreviation
        for w in words {
            if stateAbbrevToName[w] != nil {
                return w
            }
        }
        // Check for full state name (possibly multi-word like "new york")
        for (name, abbrev) in stateNameToAbbrev {
            if s.contains(name) { return abbrev }
        }
        return nil
    }

    /// True if the location string resolves to US-wide or state-only (no metro).
    private static func isUSWideOnly(_ s: String) -> Bool {
        let stripped = s.trimmingCharacters(in: .whitespaces)
        if stripped == "united states" || stripped == "usa" || stripped == "us" {
            return true
        }
        // "california united states" / "new york united states"
        if stripped.hasSuffix("united states") {
            let rest = stripped.replacingOccurrences(of: "united states", with: "")
                .trimmingCharacters(in: .whitespaces)
            // Only state name/abbrev remains → state-only
            if stateNameToAbbrev[rest] != nil || stateAbbrevToName[rest] != nil {
                return true
            }
            if rest.isEmpty { return true }
        }
        // Bare state name or abbrev
        if stateNameToAbbrev[stripped] != nil || stateAbbrevToName[stripped] != nil {
            return true
        }
        return false
    }

    private static func isUSTarget(_ target: String) -> Bool {
        let s = normalize(target.lowercased())
        if s.contains("united states") || s.contains("usa") { return true }
        if inferState(from: s) != nil { return true }
        // Well-known US metros — simple heuristic: if it contains a US state
        // abbrev or name, it's US.
        return false
    }

    // MARK: - US State Lookup Tables

    private static let stateNameToAbbrev: [String: String] = [
        "alabama": "al", "alaska": "ak", "arizona": "az", "arkansas": "ar",
        "california": "ca", "colorado": "co", "connecticut": "ct", "delaware": "de",
        "florida": "fl", "georgia": "ga", "hawaii": "hi", "idaho": "id",
        "illinois": "il", "indiana": "in", "iowa": "ia", "kansas": "ks",
        "kentucky": "ky", "louisiana": "la", "maine": "me", "maryland": "md",
        "massachusetts": "ma", "michigan": "mi", "minnesota": "mn", "mississippi": "ms",
        "missouri": "mo", "montana": "mt", "nebraska": "ne", "nevada": "nv",
        "new hampshire": "nh", "new jersey": "nj", "new mexico": "nm", "new york": "ny",
        "north carolina": "nc", "north dakota": "nd", "ohio": "oh", "oklahoma": "ok",
        "oregon": "or", "pennsylvania": "pa", "rhode island": "ri", "south carolina": "sc",
        "south dakota": "sd", "tennessee": "tn", "texas": "tx", "utah": "ut",
        "vermont": "vt", "virginia": "va", "washington": "wa", "west virginia": "wv",
        "wisconsin": "wi", "wyoming": "wy", "district of columbia": "dc",
    ]

    private static var stateAbbrevToName: [String: String] {
        Dictionary(uniqueKeysWithValues: stateNameToAbbrev.map { ($1, $0) })
    }
}
