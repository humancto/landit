import Foundation

extension String {
    /// Strips markdown code fences from AI responses and extracts the JSON object.
    /// Handles ```json ... ```, ``` ... ```, and bare JSON with surrounding text.
    func extractJSON() -> String {
        let trimmed = self.trimmingCharacters(in: .whitespacesAndNewlines)

        // ```json ... ``` or ``` ... ```
        if trimmed.hasPrefix("```") {
            var lines = trimmed.components(separatedBy: "\n")
            lines.removeFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
                lines.removeLast()
            }
            return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Find the first { and last } to extract the JSON object
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"), start < end {
            return String(trimmed[start...end])
        }

        return trimmed
    }
}
