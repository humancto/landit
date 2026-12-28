import Foundation
import GRDB

/// A `[String]` array stored as a JSON string in the database.
/// Conforms to `DatabaseValueConvertible` so GRDB auto-decodes on fetch
/// and auto-encodes on save. The database column remains TEXT.
struct JSONStringArray: Sendable, Equatable, Hashable {
    var value: [String]

    var isEmpty: Bool { value.isEmpty }

    init(value: [String] = []) {
        self.value = value
    }

    /// Create from a newline-separated string (for text field round-trips).
    init(fromLines text: String) {
        self.value = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Convert to newline-separated string (for text field display).
    var asLines: String {
        value.joined(separator: "\n")
    }
}

// MARK: - DatabaseValueConvertible

extension JSONStringArray: DatabaseValueConvertible {
    var databaseValue: DatabaseValue {
        let json = (try? String(data: JSONEncoder().encode(value), encoding: .utf8)) ?? "[]"
        return json.databaseValue
    }

    static func fromDatabaseValue(_ dbValue: DatabaseValue) -> JSONStringArray? {
        guard let string = String.fromDatabaseValue(dbValue) else { return nil }
        let decoded = (try? JSONDecoder().decode([String].self, from: Data(string.utf8))) ?? []
        return JSONStringArray(value: decoded)
    }
}

// MARK: - Codable

extension JSONStringArray: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        // Try decoding as a JSON string first (DB column format)
        if let jsonString = try? container.decode(String.self) {
            self.value = (try? JSONDecoder().decode([String].self, from: Data(jsonString.utf8))) ?? []
        } else {
            // Fallback: decode as a direct array (e.g., from a JSON API)
            self.value = (try? container.decode([String].self)) ?? []
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        // Encode as JSON string (matching DB column format)
        let json = (try? String(data: JSONEncoder().encode(value), encoding: .utf8)) ?? "[]"
        try container.encode(json)
    }
}

// MARK: - ExpressibleByArrayLiteral

extension JSONStringArray: ExpressibleByArrayLiteral {
    init(arrayLiteral elements: String...) {
        self.value = elements
    }
}
