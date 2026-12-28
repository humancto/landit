import Foundation

/// Scrubs secrets and personal data from diagnostics text before it is shown
/// or copied to the pasteboard.
///
/// Over-redaction is acceptable; leaking a credential is not. Rules run in a
/// fixed order: the home directory first (so the username never survives into
/// a later match), then specific credential shapes, then emails, then a
/// catch-all for long hex or base64-looking runs.
enum DiagnosticsRedactor {
    static let keyPlaceholder = "[REDACTED_KEY]"
    static let tokenPlaceholder = "[REDACTED]"
    static let emailPlaceholder = "[REDACTED_EMAIL]"

    private struct Rule {
        let regex: NSRegularExpression
        let template: String
    }

    private static func rule(_ pattern: String, _ template: String) -> Rule {
        // Patterns are compile-time constants; a failure here is a programmer error.
        // swiftlint:disable:next force_try
        Rule(regex: try! NSRegularExpression(pattern: pattern), template: template)
    }

    private static let field = #"(?:api[-_]?key|app[-_]?(?:key|id)|(?:access|refresh|id)[-_]?token|client[-_]?secret|password|token|secret|key)"#
    private static let quotedField = #"(?:\#(field)|authorization|(?:set-)?cookie)"#
    private static let credentialRules: [Rule] = [
        // Consume quoted values before looking for separators. Escaped quotes,
        // spaces and commas are part of the value, as in a JSON log entry.
        rule(#"(?i)\b(\#(quotedField)["']?[ \t]*[:=][ \t]*)"(?:\\.|[^"\\\r\n])*(?:"|(?=[\r\n]|$))"#,
             "$1\"\(tokenPlaceholder)\""),
        rule(#"(?i)\b(\#(quotedField)["']?[ \t]*[:=][ \t]*)'(?:\\.|[^'\\\r\n])*(?:'|(?=[\r\n]|$))"#,
             "$1'\(tokenPlaceholder)'"),
        // Headers can contain multiple credentials or a non-Bearer auth scheme.
        rule(#"(?i)\b(authorization[ \t]*[:=][ \t]*(?:(?:bearer|basic)[ \t]+)?)[^\r\n]+"#,
             "$1\(tokenPlaceholder)"),
        rule(#"(?i)\b((?:(?:set-)?cookie|api[-_]?key|app[-_]?(?:key|id))[ \t]*:[ \t]*)[^\r\n]+"#,
             "$1\(tokenPlaceholder)"),
        rule(#"\b(?:phc_|phx_|sb_publishable_|sb_secret_|github_pat_|gh[pousr]_)[A-Za-z0-9_-]{6,}"#, keyPlaceholder),
        // Authorization headers: "Bearer <token>" (any case).
        rule(#"(?i)\bbearer\s+[A-Za-z0-9._~+/=\-]+"#, "Bearer \(tokenPlaceholder)"),
        // Credential-looking query/form parameters (Adzuna app_id/app_key, etc.).
        rule(#"(?i)\b(\#(field)["']?[ \t]*[:=][ \t]*)[^&\s"']+"#, "$1\(tokenPlaceholder)"),
        // OpenAI / Anthropic style keys: sk-..., sk-proj-..., sk-ant-...
        rule(#"\bsk-[A-Za-z0-9_\-]{8,}"#, keyPlaceholder),
        // Google API keys.
        rule(#"\bAIza[0-9A-Za-z_\-]{20,}"#, keyPlaceholder),
        // Groq keys.
        rule(#"\bgsk_[A-Za-z0-9]{16,}"#, keyPlaceholder),
        // Emails.
        rule(#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, emailPlaceholder),
        // Other users' home directories that are not the current home.
        rule(#"/Users/[^/\s"']+"#, "/Users/[user]"),
    ]

    /// 32+ characters of hex, or base64/base64url alphabet. Filtered further in
    /// `redactLongRuns` so plain words and UUIDs are left readable.
    private static let longRun = rule(#"[A-Za-z0-9+/_\-]{32,}={0,2}"#, "")
    private static let uuid = rule(
        #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#, "")

    static func redact(_ text: String, homeDirectory: String = NSHomeDirectory()) -> String {
        var output = text
        let home = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        if home.count > 1 {
            output = output.replacingOccurrences(of: home, with: "~")
        }
        for rule in credentialRules {
            let range = NSRange(output.startIndex..., in: output)
            output = rule.regex.stringByReplacingMatches(
                in: output, range: range, withTemplate: rule.template)
        }
        return redactLongRuns(output)
    }

    private static func redactLongRuns(_ text: String) -> String {
        let ns = text as NSString
        let matches = longRun.regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = ""
        var cursor = 0
        for match in matches {
            let candidate = ns.substring(with: match.range)
            // Mangled Swift symbols ($s6Landit...) in crash frames stay readable.
            let followsDollar = match.range.location > 0
                && ns.character(at: match.range.location - 1) == 0x24
            guard !followsDollar, looksLikeSecret(candidate) else { continue }
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += tokenPlaceholder
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    /// A run is treated as a secret when it mixes digits and letters (plain
    /// words, identifiers, and file paths rarely do across 32+ characters),
    /// or is pure hex. UUIDs are kept: crash incident ids are useful.
    private static func looksLikeSecret(_ run: String) -> Bool {
        if uuid.regex.firstMatch(in: run, range: NSRange(location: 0, length: (run as NSString).length)) != nil {
            return false
        }
        let segments = run.split(whereSeparator: { $0 == "/" })
        // A path-like run (several short segments) is not a token.
        if segments.count > 2, segments.allSatisfy({ $0.count < 32 }) {
            return false
        }
        let hasDigit = run.contains(where: \.isNumber)
        let hasLetter = run.contains(where: \.isLetter)
        return hasDigit && hasLetter || run.allSatisfy(\.isHexDigit) && run.count >= 32
    }
}
