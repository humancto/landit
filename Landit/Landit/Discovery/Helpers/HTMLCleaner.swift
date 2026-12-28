import Foundation

/// Shared HTML entity decoding and tag stripping used by all discovery sources.
enum HTMLCleaner {
    /// Strip HTML tags and decode common entities.
    static func strip(_ html: String) -> String {
        var s = html
            .replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<p>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "</p>", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        s = decodeEntities(s)
        // Collapse whitespace runs (but preserve newlines)
        s = s.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Decode named and numeric HTML entities.
    static func decodeEntities(_ s: String) -> String {
        var result = s
        // Named entities
        let named: [(String, String)] = [
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&apos;", "'"),
            ("&nbsp;", " "),
            ("&ndash;", "–"),
            ("&mdash;", "—"),
            ("&lsquo;", "\u{2018}"),
            ("&rsquo;", "\u{2019}"),
            ("&ldquo;", "\u{201C}"),
            ("&rdquo;", "\u{201D}"),
            ("&bull;", "•"),
            ("&hellip;", "…"),
        ]
        for (entity, replacement) in named {
            result = result.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
        }
        // Hex entities: &#x2F; → /  &#x27; → '  etc.
        result = replaceRegex(in: result, pattern: "&#x([0-9a-fA-F]+);") { match in
            let hex = String(match.dropFirst(3).dropLast(1))
            if let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) {
                return String(scalar)
            }
            return match
        }
        // Decimal entities: &#39; → '  &#47; → /  etc.
        result = replaceRegex(in: result, pattern: "&#([0-9]+);") { match in
            let num = String(match.dropFirst(2).dropLast(1))
            if let code = UInt32(num), let scalar = Unicode.Scalar(code) {
                return String(scalar)
            }
            return match
        }
        return result
    }

    private static func replaceRegex(
        in string: String,
        pattern: String,
        transform: (String) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return string }
        let nsRange = NSRange(string.startIndex..., in: string)
        var result = string
        for match in regex.matches(in: string, range: nsRange).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: transform(String(result[range])))
        }
        return result
    }
}
