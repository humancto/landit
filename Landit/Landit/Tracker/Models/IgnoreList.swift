import Foundation
import CryptoKit
import GRDB

struct IgnoredHash: Codable, Sendable {
    var hash: String
    var title: String?
    var company: String?
    var ignoredAt: String?
}

extension IgnoredHash: FetchableRecord, PersistableRecord {
    static let databaseTableName = "ignoredHashes"
}

enum IgnoreList {
    static func makeHash(title: String, company: String) -> String {
        let normalized = "\(title.lowercased().trimmingCharacters(in: .whitespaces))|\(company.lowercased().trimmingCharacters(in: .whitespaces))"
        let digest = Insecure.MD5.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
