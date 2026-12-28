import Foundation
import os

/// Tracks SerpAPI Google Jobs usage against the BYOK free tier (250/month)
/// plus our own safety ceilings. Every call MUST go through `canCall()` and
/// `recordCall()` — if anything bypasses this, the user can accidentally
/// burn their entire free tier on one click.
///
/// State persists to UserDefaults keyed by YYYY-MM so the counter auto-resets
/// on month rollover without any cron job.
///
/// Safety model (deliberately strict — user money is at stake):
///
/// - **Monthly cap: 240** — 10-call buffer under the 250 free tier ceiling.
/// - **Daily cap: 15** — Prevents a single day from burning a whole month.
/// - **Cooldown: 30s** — Kills double-tap / retry storms.
/// - **No pagination** — Page 1 only. Nobody goes past page 1.
/// - **No background scheduler calls** — Manual Discovery runs only.
/// - **No auto-retry** — A failed call still costs a credit.
actor SerpApiUsageTracker {
    static let shared = SerpApiUsageTracker()

    // MARK: - Limits (tuned for real usage — not hypothetical edge cases)

    static let monthlyCap = 240         // 10 under the 250 free tier ceiling
    static let dailyCap = 15            // ~half a typical day's worth of runs
    static let cooldownSeconds: TimeInterval = 30

    // MARK: - Persisted state

    private let logger = Logger(subsystem: "com.landit.app", category: "SerpApi.Usage")
    private let defaults = UserDefaults.standard

    // Keys are scoped by YYYY-MM / YYYY-MM-DD so rollover is free.
    private var monthKey: String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM"
        df.timeZone = TimeZone.current
        return "landit.serpapi.usage.month.\(df.string(from: Date()))"
    }

    private var dayKey: String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone.current
        return "landit.serpapi.usage.day.\(df.string(from: Date()))"
    }

    private let lastCallKey = "landit.serpapi.usage.lastCallAt"

    // MARK: - Public API

    struct UsageSnapshot: Sendable {
        let monthlyUsed: Int
        let monthlyCap: Int
        let dailyUsed: Int
        let dailyCap: Int
        let lastCallAt: Date?
        let secondsUntilCooldownEnds: Int

        var monthlyRemaining: Int { max(0, monthlyCap - monthlyUsed) }
        var dailyRemaining: Int { max(0, dailyCap - dailyUsed) }
        var monthlyPercent: Double { Double(monthlyUsed) / Double(monthlyCap) }
    }

    enum BlockReason: Error, LocalizedError, Sendable {
        case monthlyCapReached(used: Int, cap: Int)
        case dailyCapReached(used: Int, cap: Int)
        case cooldownActive(secondsRemaining: Int)

        var errorDescription: String? {
            switch self {
            case .monthlyCapReached(let used, let cap):
                return "SerpAPI monthly cap reached: \(used)/\(cap). Resets on the 1st."
            case .dailyCapReached(let used, let cap):
                return "SerpAPI daily cap reached: \(used)/\(cap). Resets at midnight."
            case .cooldownActive(let seconds):
                return "SerpAPI cooldown active — wait \(seconds)s before the next call."
            }
        }
    }

    /// Check if a call is allowed right now. Throws a specific `BlockReason`
    /// if any ceiling would be violated so the UI can show a precise message.
    func canCall() throws {
        let m = defaults.integer(forKey: monthKey)
        if m >= Self.monthlyCap {
            throw BlockReason.monthlyCapReached(used: m, cap: Self.monthlyCap)
        }

        let d = defaults.integer(forKey: dayKey)
        if d >= Self.dailyCap {
            throw BlockReason.dailyCapReached(used: d, cap: Self.dailyCap)
        }

        if let last = defaults.object(forKey: lastCallKey) as? Date {
            let elapsed = Date().timeIntervalSince(last)
            if elapsed < Self.cooldownSeconds {
                let remaining = Int(ceil(Self.cooldownSeconds - elapsed))
                throw BlockReason.cooldownActive(secondsRemaining: remaining)
            }
        }
    }

    /// Record a successful call. Increments month + day counters and stamps
    /// the cooldown. Call AFTER the HTTP request returns (success or failure
    /// — both count against the quota because SerpAPI charges for failures
    /// too, unless they 429 or 5xx before reaching the engine).
    func recordCall() {
        let m = defaults.integer(forKey: monthKey)
        defaults.set(m + 1, forKey: monthKey)

        let d = defaults.integer(forKey: dayKey)
        defaults.set(d + 1, forKey: dayKey)

        defaults.set(Date(), forKey: lastCallKey)

        logger.info("SerpAPI call recorded — month: \(m + 1)/\(Self.monthlyCap), day: \(d + 1)/\(Self.dailyCap)")
    }

    /// Current usage snapshot for Settings UI. Safe to call from anywhere.
    func snapshot() -> UsageSnapshot {
        let m = defaults.integer(forKey: monthKey)
        let d = defaults.integer(forKey: dayKey)
        let last = defaults.object(forKey: lastCallKey) as? Date

        let cooldownRemaining: Int
        if let last {
            let elapsed = Date().timeIntervalSince(last)
            cooldownRemaining = max(0, Int(ceil(Self.cooldownSeconds - elapsed)))
        } else {
            cooldownRemaining = 0
        }

        return UsageSnapshot(
            monthlyUsed: m,
            monthlyCap: Self.monthlyCap,
            dailyUsed: d,
            dailyCap: Self.dailyCap,
            lastCallAt: last,
            secondsUntilCooldownEnds: cooldownRemaining
        )
    }

    /// Manual reset — for when the user upgrades their SerpAPI plan and wants
    /// the local cap to match their real quota.
    func reset() {
        defaults.removeObject(forKey: monthKey)
        defaults.removeObject(forKey: dayKey)
        defaults.removeObject(forKey: lastCallKey)
        logger.info("SerpAPI usage counters manually reset")
    }
}
