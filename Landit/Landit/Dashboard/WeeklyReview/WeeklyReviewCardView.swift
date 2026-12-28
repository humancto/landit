import Foundation
import SwiftUI

// MARK: - Export

/// Weekly-review wrapper over `ShareCardRenderer`: view, file name and strings.
@MainActor
enum WeeklyReviewImageExporter {
    /// PNG of the card at 2x: exactly 2400x1260 px.
    static func renderPNG(review: WeeklyReview) throws -> Data {
        try ShareCardRenderer.renderPNG(WeeklyReviewCardView(review: review))
    }

    /// `Landit-Week-in-Review-<yyyy-MM-dd>.png`, dated by the window's last day.
    /// Gregorian + POSIX on purpose: this is a file name, never compared with DB data.
    static func suggestedFileName(for review: WeeklyReview, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: review.windowEnd)
        let stamp = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "Landit-Week-in-Review-\(ShareCardRenderer.fileSafe(stamp)).png"
    }

    nonisolated static var defaultShareRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LanditWeeklyReview", isDirectory: true)
    }

    static let saveText = ShareCardRenderer.SaveText(
        panelTitle: "Save Week in Review",
        savedToast: "Week in review saved",
        failedToast: "Couldn't save the week in review image"
    )
}

// MARK: - View

/// The 1200x630 pt weekly review share card, rendered by `ShareCardRenderer`.
/// Counts only (no companies, roles or notes) and the fixed `ShareCardPalette`,
/// so the image is the same in any appearance.
struct WeeklyReviewCardView: View {
    let review: WeeklyReview

    static let size = ShareCardRenderer.pointSize
    static let outerMargin: CGFloat = 64
    static let innerPadding: CGFloat = 40
    static let missing = "—"

    private typealias Palette = ShareCardPalette

    private struct Stat: Identifiable {
        let id: String
        let value: String
        let caption: String?
        let color: Color
    }

    private var stats: [Stat] {
        [
            Stat(id: "Applications sent", value: "\(review.applicationsSent)", caption: nil, color: .landitGreen),
            Stat(id: "Interviews this week", value: "\(review.interviewsThisWeek)", caption: nil, color: .landitPurple),
            Stat(id: "Practice sessions", value: "\(review.practiceSessions)", caption: nil, color: .landitBlue),
            Stat(id: "Response rate", value: Self.percent(review.responseRate), caption: "all time", color: .landitOrange),
            Stat(id: "Practice streak", value: "\(review.practiceStreak)", caption: "days", color: .landitRed),
        ]
    }

    static func percent(_ rate: Double?) -> String {
        guard let rate else { return missing }
        return "\(Int((rate * 100).rounded()))%"
    }

    var body: some View {
        ZStack {
            Palette.bg

            VStack(alignment: .leading, spacing: 0) {
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color.landitBlue, Color.landitPurple.opacity(0.35)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    .frame(height: 6)

                HStack(alignment: .firstTextBaseline) {
                    Text("Your job search this week")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(Palette.textPrimary)
                    Spacer()
                    Text(review.rangeLabel)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                }
                .padding(.top, 22)
                .padding(.bottom, 28)

                HStack(spacing: 16) {
                    ForEach(stats) { stat in
                        tile(stat)
                    }
                }

                Spacer(minLength: 0)

                Text(review.encouragement)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)

                HStack {
                    Spacer()
                    Text("Landit")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.textTertiary)
                }
                .padding(.top, 12)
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

    private func tile(_ stat: Stat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(stat.value)
                .font(.system(size: 52, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(stat.color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(stat.id)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(stat.caption ?? " ")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.textTertiary)
                .lineLimit(1)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Empty") {
    WeeklyReviewCardView(review: .previewEmpty)
        .scaleEffect(0.5).frame(width: 600, height: 315)
}

#Preview("Quiet week") {
    WeeklyReviewCardView(review: .previewQuiet)
        .scaleEffect(0.5).frame(width: 600, height: 315)
}

#Preview("Populated") {
    WeeklyReviewCardView(review: .previewPopulated)
        .scaleEffect(0.5).frame(width: 600, height: 315)
}

#Preview("3-digit counts") {
    WeeklyReviewCardView(review: .previewLarge)
        .scaleEffect(0.5).frame(width: 600, height: 315)
}
#endif
