import Foundation
import GRDB

struct Offer: Codable, Identifiable, Sendable {
    var id: String
    /// Optional because an offer can be entered before it is linked to a
    /// pipeline application. A blank string is not a valid foreign key.
    var applicationId: String?
    /// Human-readable identity for standalone offers and imported offer
    /// letters. The original model had no way to distinguish two offers.
    var company: String?
    var baseSalary: Int?
    var equityValue: Int?
    var equityVestingYears: Int
    var signingBonus: Int?
    var annualBonusPct: Double?
    var remotePolicy: String?
    var ptoDays: Int?
    var benefitsNotes: String
    var offerDate: String?
    var deadline: String?
    var status: String
    var notes: String
    var createdAt: String?
    var updatedAt: String?
}

extension Offer: FetchableRecord, PersistableRecord {
    static let databaseTableName = "offers"
}

extension Offer {
    static func new(applicationId: String? = nil, company: String? = nil) -> Offer {
        Offer(
            id: UUID().uuidString,
            applicationId: applicationId,
            company: company,
            equityVestingYears: 4,
            benefitsNotes: "",
            status: "pending",
            notes: ""
        )
    }

    static func wholeDollars(_ amount: String) -> Int? {
        let value = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.wholeMatch(of: #/[$]?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)/#) != nil else { return nil }
        return Int(value.filter(\.isNumber))
    }

    var validCompensation: Bool {
        [baseSalary, equityValue, signingBonus, ptoDays].compactMap { $0 }.allSatisfy { $0 >= 0 }
            && equityVestingYears > 0 && (annualBonusPct == nil || annualBonusAmount != nil)
            && computedTotal != nil
    }

    /// Equity value vesting in one year, or nil when no equity was entered.
    var equityPerYear: Int? {
        // Manual entry and AI extraction can both produce a zero/negative
        // vesting period. Never let malformed input crash the comparison UI.
        equityValue.map { $0 / max(equityVestingYears, 1) }
    }

    /// Target annual bonus in dollars, or nil when no bonus percentage was entered.
    var annualBonusAmount: Int? {
        guard let percent = annualBonusPct, percent.isFinite, percent >= 0 else { return nil }
        return Int(exactly: (Double(baseSalary ?? 0) * percent / 100).rounded(.towardZero))
    }

    /// First-year total compensation
    var totalFirstYearComp: Int {
        computedTotal ?? 0
    }

    private var computedTotal: Int? {
        var value = 0
        for amount in [baseSalary, equityPerYear, signingBonus, annualBonusAmount].compactMap({ $0 }) {
            let (sum, overflow) = value.addingReportingOverflow(amount)
            guard !overflow else { return nil }
            value = sum
        }
        return value
    }
}

enum OfferStatus: String, CaseIterable, Sendable {
    case pending
    case accepted
    case declined
    case expired
    case negotiating
}
