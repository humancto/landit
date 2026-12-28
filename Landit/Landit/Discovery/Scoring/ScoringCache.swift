import Foundation
import CryptoKit

actor ScoringCache {
    private var cache: [String: ScoreResult] = [:]
    private let maxEntries = 1000

    func get(prompt: String) -> ScoreResult? {
        let key = hashKey(prompt)
        return cache[key]
    }

    func set(prompt: String, result: ScoreResult) {
        let key = hashKey(prompt)
        if cache.count >= maxEntries {
            // Remove oldest (simple FIFO by removing first)
            if let first = cache.keys.first {
                cache.removeValue(forKey: first)
            }
        }
        cache[key] = result
    }

    func clear() {
        cache.removeAll()
    }

    var count: Int { cache.count }

    private func hashKey(_ prompt: String) -> String {
        let digest = SHA256.hash(data: Data(prompt.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(32).description
    }
}
