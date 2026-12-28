import Foundation
import SwiftUI

// MARK: - Model

/// Everything the offer-comparison share card shows, as a pure value.
///
/// Built only from compensation numbers, a canonical remote-policy category and
/// PTO days. Company names appear only when `revealCompanies` is true; otherwise
/// columns are "Offer A/B/C". Free-text fields (`remotePolicy`, `notes`,
/// `benefitsNotes`, `status`, dates) never reach the card verbatim, because an
/// AI-extracted remote policy like "Hybrid, 3 days in Acme's SF office" would
/// otherwise leak the company.
struct OfferComparisonCardModel: Sendable, Hashable {
    struct Column: Sendable, Hashable {
        let label: String
        let base: String
        let equity: String
        let bonus: String
        let total: String
        let remote: String
        let pto: String
        let isTop: Bool
    }

    static let minOffers = 2
    static let maxOffers = 3
    static let maxLabelLength = 28
    static let missing = "—"

    let columns: [Column]
    let companiesRevealed: Bool
    let fileDateStamp: String

    /// Offers that may appear on a card: the sample offer is never shared (KIN-42).
    static func shareableOffers(_ offers: [Offer]) -> [Offer] {
        offers.filter { !SampleData.isSampleOfferID($0.id) }
    }

    /// Whether these offers can produce a card (at least two real ones).
    static func isShareable(_ offers: [Offer]) -> Bool {
        shareableOffers(offers).count >= minOffers
    }

    /// Card for the first `maxOffers` offers in display order, or nil for fewer than two.
    ///
    /// - Parameters:
    ///   - companyFallbacks: offer id -> company name from the linked application,
    ///     used when the offer itself has no company. Only read when revealing.
    static func make(
        offers: [Offer],
        revealCompanies: Bool,
        companyFallbacks: [String: String] = [:],
        locale: Locale = .current,
        now: Date = .now,
        timeZone: TimeZone = .current
    ) -> OfferComparisonCardModel? {
        guard isShareable(offers) else { return nil }
        let shown = Array(shareableOffers(offers).prefix(maxOffers))
        let topTotal = shown.map(\.totalFirstYearComp).max() ?? 0
        let hasUniqueTop = shown.filter { $0.totalFirstYearComp == topTotal }.count == 1

        let columns = shown.enumerated().map { index, offer in
            let letter = "Offer \(Character(UnicodeScalar(UInt8(65 + index))))"
            let label: String = {
                guard revealCompanies else { return letter }
                let name = [offer.company, companyFallbacks[offer.id]]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty }
                guard let name else { return letter }
                return name.count > maxLabelLength
                    ? String(name.prefix(maxLabelLength - 1)) + "…"
                    : name
            }()

            let bonusParts = [offer.annualBonusAmount, offer.signingBonus].compactMap { $0 }
            return Column(
                label: label,
                base: offer.baseSalary.map { compactCurrency($0, locale: locale) } ?? missing,
                equity: offer.equityPerYear.map { compactCurrency($0, locale: locale) } ?? missing,
                bonus: bonusParts.isEmpty ? missing : compactCurrency(bonusParts.reduce(0, +), locale: locale),
                total: compactCurrency(offer.totalFirstYearComp, locale: locale),
                remote: remoteCategory(offer.remotePolicy),
                pto: offer.ptoDays.map { "\($0) days" } ?? missing,
                isTop: hasUniqueTop && offer.totalFirstYearComp == topTotal
            )
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        let stamp = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)

        return OfferComparisonCardModel(
            columns: columns,
            companiesRevealed: revealCompanies,
            fileDateStamp: stamp
        )
    }

    /// Maps free-text remote policy to Remote / Hybrid / On-site, or "—".
    /// Never returns the input text, so it cannot carry a company or office name.
    static func remoteCategory(_ policy: String?) -> String {
        guard let text = policy?.lowercased(), !text.isEmpty else { return missing }
        if text.contains("hybrid") { return "Hybrid" }
        let negated = ["no remote", "not remote", "non-remote", "non remote"]
        if negated.contains(where: text.contains) { return "On-site" }
        if text.contains("remote") || text.contains("wfh") || text.contains("work from home") { return "Remote" }
        let onsite = ["on-site", "onsite", "on site", "in-office", "in office", "in person", "in-person", "office"]
        if onsite.contains(where: text.contains) { return "On-site" }
        return missing
    }

    /// "$185k", "$1.25M", "$900": short enough for a three-column card.
    static func compactCurrency(_ value: Int, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.minimumFractionDigits = 0
        let magnitude = abs(value)
        let (scaled, suffix): (Double, String) = {
            if magnitude >= 1_000_000 {
                formatter.maximumFractionDigits = 2
                return (Double(value) / 1_000_000, "M")
            }
            if magnitude >= 1_000 {
                formatter.maximumFractionDigits = 0
                return ((Double(value) / 1_000).rounded(), "k")
            }
            formatter.maximumFractionDigits = 0
            return (Double(value), "")
        }()
        let number = formatter.string(from: NSNumber(value: scaled)) ?? "\(Int(scaled))"
        return number + suffix
    }
}

// MARK: - Export

/// Offer-card wrapper over `ShareCardRenderer`: view, file name and strings.
@MainActor
enum OfferComparisonImageExporter {
    /// PNG of the card at 2x: exactly 2400x1260 px.
    static func renderPNG(model: OfferComparisonCardModel) throws -> Data {
        try ShareCardRenderer.renderPNG(OfferComparisonCardView(model: model))
    }

    static func suggestedFileName(for model: OfferComparisonCardModel) -> String {
        "Landit-Offer-Comparison-\(ShareCardRenderer.fileSafe(model.fileDateStamp)).png"
    }

    nonisolated static var defaultShareRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LanditOfferCards", isDirectory: true)
    }

    static let saveText = ShareCardRenderer.SaveText(
        panelTitle: "Save Offer Comparison",
        savedToast: "Offer comparison saved",
        failedToast: "Couldn't save the offer comparison image"
    )
}

// MARK: - View

/// The 1200x630 pt offer-comparison share card, rendered by `ShareCardRenderer`.
/// Uses the fixed `ShareCardPalette` so the image is the same in any appearance.
struct OfferComparisonCardView: View {
    let model: OfferComparisonCardModel

    static let size = ShareCardRenderer.pointSize
    static let outerMargin: CGFloat = 64
    static let innerPadding: CGFloat = 40
    private static let labelWidth: CGFloat = 190
    private static let rowHeight: CGFloat = 40

    private typealias Palette = ShareCardPalette

    private var rows: [(title: String, value: (OfferComparisonCardModel.Column) -> String, emphasis: Bool)] {
        [
            ("Base", { $0.base }, false),
            ("Equity / yr", { $0.equity }, false),
            ("Bonus + signing", { $0.bonus }, false),
            ("Year-1 total", { $0.total }, true),
            ("Remote", { $0.remote }, false),
            ("PTO", { $0.pto }, false),
        ]
    }

    var body: some View {
        ZStack {
            Palette.bg

            VStack(alignment: .leading, spacing: 0) {
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color.landitGreen, Color.landitGreen.opacity(0.25)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    .frame(height: 6)

                HStack(alignment: .firstTextBaseline) {
                    Text("Offer comparison")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(Palette.textPrimary)
                    Spacer()
                    Text("\(model.columns.count) offers, year one")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Palette.textSecondary)
                }
                .padding(.top, 22)
                .padding(.bottom, 14)

                table

                Spacer(minLength: 0)

                HStack {
                    Text("Year-1 total = base + equity / yr + bonus + signing")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Palette.textTertiary)
                    Spacer()
                    Text("Compared with Landit")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            .padding(Self.innerPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Palette.panel)
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(Self.outerMargin)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var table: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.labelWidth)
                ForEach(Array(model.columns.enumerated()), id: \.offset) { _, column in
                    Text(column.label)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(column.isTop ? Color.landitGreen : Palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.trailing, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: Self.rowHeight)

            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Rectangle().fill(Palette.border).frame(height: 1)
                HStack(spacing: 0) {
                    Text(row.title)
                        .font(.system(size: 18, weight: row.emphasis ? .bold : .medium))
                        .foregroundStyle(row.emphasis ? Palette.textPrimary : Palette.textSecondary)
                        .frame(width: Self.labelWidth, alignment: .leading)
                    ForEach(Array(model.columns.enumerated()), id: \.offset) { _, column in
                        Text(row.value(column))
                            .font(.system(size: row.emphasis ? 24 : 20,
                                          weight: row.emphasis ? .bold : .semibold,
                                          design: .rounded))
                            .foregroundStyle(row.emphasis && column.isTop ? Color.landitGreen : Palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.trailing, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(height: Self.rowHeight)
            }
        }
    }
}

// MARK: - Previews

#if DEBUG
enum OfferComparisonPreviewFixtures {
    static func offers() -> [Offer] {
        var a = Offer.new(company: "Example Co")
        a.baseSalary = 185_000; a.equityValue = 400_000; a.signingBonus = 25_000
        a.annualBonusPct = 15; a.remotePolicy = "Hybrid, 3 days in office"; a.ptoDays = 20
        var b = Offer.new(company: "Sample Labs")
        b.baseSalary = 210_000; b.equityValue = 120_000; b.annualBonusPct = 10
        b.remotePolicy = "Fully remote"; b.ptoDays = 25
        var c = Offer.new(company: "Demo Inc")
        c.baseSalary = 170_000; c.signingBonus = 40_000; c.remotePolicy = "On-site"
        return [a, b, c]
    }
}

#Preview("Anonymized") {
    if let model = OfferComparisonCardModel.make(offers: OfferComparisonPreviewFixtures.offers(), revealCompanies: false) {
        OfferComparisonCardView(model: model)
            .scaleEffect(0.5).frame(width: 600, height: 315)
    }
}

#Preview("Revealed, two offers") {
    if let model = OfferComparisonCardModel.make(
        offers: Array(OfferComparisonPreviewFixtures.offers().prefix(2)), revealCompanies: true
    ) {
        OfferComparisonCardView(model: model)
            .scaleEffect(0.5).frame(width: 600, height: 315)
    }
}
#endif
