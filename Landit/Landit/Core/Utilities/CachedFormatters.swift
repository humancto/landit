import Foundation

enum CachedFormatters {
    /// Thread-safe shared instance — ISO8601DateFormatter inherits from Formatter,
    /// which is documented thread-safe. No call site mutates formatOptions or timeZone.
    nonisolated(unsafe) static let iso8601 = ISO8601DateFormatter()
}
