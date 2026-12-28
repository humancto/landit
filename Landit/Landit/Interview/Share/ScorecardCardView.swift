import Foundation
import SwiftUI

// MARK: - Model

/// Everything the share card shows, as a pure value.
///
/// Built only from score fields, the interview type / difficulty / mode enums,
/// the date and (optionally) a resolved role label. It never reads
/// `transcript`, `summary`, `suggestedAnswers`, `jobDescription` or
/// `resumeContext`: the transcript is private, and `summary` can hold the raw
/// model response when feedback generation falls back.
struct ScorecardCardModel: Sendable, Hashable {
    struct Dimension: Sendable, Hashable {
        let name: String
        let score: Int
    }

    /// The four category names FeedbackGenerator asks for, in card order.
    /// Anything else the model invents is dropped so it cannot carry a company name.
    static let canonicalDimensions = ["Technical", "Communication", "Problem Solving", "Cultural Fit"]
    static let maxDimensions = 3
    static let maxNoteLength = 140

    let headline: String
    let modeLabel: String?
    let roleLine: String?
    let difficulty: String
    let overallScore: Int
    let grade: String
    let dimensions: [Dimension]
    let strength: String?
    let improvement: String?
    let dateText: String
    let fileDateStamp: String
    let isShareable: Bool

    static func make(
        session: InterviewSession,
        roleLabel: String?,
        hideRole: Bool,
        timeZone: TimeZone = .current
    ) -> ScorecardCardModel {
        let overall = clamp(session.overallScore)
        let dates = dateStrings(session.date, timeZone: timeZone)

        let role: String? = {
            guard !hideRole, let label = roleLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !label.isEmpty else { return nil }
            return label
        }()

        let strength = hideRole ? nil : firstNote(decodeStrings(session.strengths))
        let improvement = hideRole ? nil : firstNote(decodeStrings(session.weaknesses))

        return ScorecardCardModel(
            headline: "\(typeName(session.interviewType)) interview",
            modeLabel: modeLabel(session.mode),
            roleLine: role,
            difficulty: difficultyName(session.difficulty),
            overallScore: overall,
            grade: ScoreGrade.letter(overall),
            dimensions: dimensions(from: decodeCategories(session.categoryScores)),
            strength: strength,
            improvement: improvement,
            dateText: dates.display,
            fileDateStamp: dates.stamp,
            isShareable: isShareable(session)
        )
    }

    /// False for sample sessions and for sessions whose score is not a real result: the live "feedback pending"
    /// placeholder and FeedbackGenerator's canned fallback. Reads only the session and
    /// works on the decoded categories before the canonical-name filter.
    static func isShareable(_ session: InterviewSession) -> Bool {
        // (0) Sample data is fictional and must never leave the app as a share image (KIN-42).
        if SampleData.isSampleSessionID(session.id) { return false }

        let categories = decodeCategories(session.categoryScores)

        // (a) Live placeholder saved before feedback arrives.
        if session.overallScore == 0 && categories.isEmpty { return false }

        // (b) FeedbackGenerator fallback, recognised by its marker text.
        if categories.contains(where: { $0.feedback == FeedbackGenerator.fallbackFeedbackMarker }) {
            return false
        }

        // (c) Structural shape of the fallback, in case the marker is ever reworded.
        let canonical = Set(canonicalDimensions.map { $0.lowercased() })
        let names = categories.map { $0.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        if session.overallScore == 50,
           categories.count == canonical.count,
           Set(names) == canonical,
           categories.allSatisfy({ $0.score == 50 }),
           decodeStrings(session.strengths) == ["Completed the interview"],
           decodeStrings(session.weaknesses).isEmpty {
            return false
        }
        return true
    }

    // MARK: Helpers

    static func clamp(_ score: Int) -> Int { min(max(score, 0), 100) }

    private static func typeName(_ raw: String) -> String {
        if let type = InterviewType(rawValue: raw) { return type.displayName }
        let fallback = raw.replacingOccurrences(of: "_", with: " ").capitalized
        return fallback.isEmpty ? "Practice" : fallback
    }

    private static func difficultyName(_ raw: String) -> String {
        DifficultyLevel(rawValue: raw)?.displayName ?? raw.capitalized
    }

    private static func modeLabel(_ raw: String?) -> String? {
        guard let raw, let mode = InterviewMode(rawValue: raw) else { return nil }
        switch mode {
        case .text: return "Text"
        case .audioOnly: return "Voice"
        case .audioVideo: return "Voice + video"
        }
    }

    private static func dimensions(from categories: [CategoryScore]) -> [Dimension] {
        var result: [Dimension] = []
        for name in canonicalDimensions {
            let key = name.lowercased()
            if let match = categories.first(where: {
                $0.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
            }) {
                result.append(Dimension(name: name, score: clamp(match.score)))
            }
        }
        return Array(result.prefix(maxDimensions))
    }

    private static func firstNote(_ items: [String]) -> String? {
        for item in items {
            let collapsed = item
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            guard !collapsed.isEmpty else { continue }
            if collapsed.count > maxNoteLength {
                return String(collapsed.prefix(maxNoteLength - 1)) + "\u{2026}"
            }
            return collapsed
        }
        return nil
    }

    /// Parses the stored ISO8601 date once and formats both the card text and the
    /// file stamp from that one `Date` in one time zone, so they always agree.
    private static func dateStrings(_ raw: String, timeZone: TimeZone) -> (display: String, stamp: String) {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        guard let date = plain.date(from: raw) ?? fractional.date(from: raw) else {
            let stamp = String(raw.prefix(10))
            return (stamp, stamp)
        }

        let display = DateFormatter()
        display.locale = Locale(identifier: "en_US_POSIX")
        display.timeZone = timeZone
        display.dateFormat = "MMM d, yyyy"

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = timeZone
        stamp.dateFormat = "yyyy-MM-dd"

        return (display.string(from: date), stamp.string(from: date))
    }

    private static func decodeCategories(_ json: String) -> [CategoryScore] {
        guard let data = json.data(using: .utf8) else { return [] }
        do {
            return try JSONDecoder().decode([CategoryScore].self, from: data)
        } catch {
            return []
        }
    }

    private static func decodeStrings(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8) else { return [] }
        do {
            return try JSONDecoder().decode([String].self, from: data)
        } catch {
            return []
        }
    }
}

// MARK: - View

/// The 1200x630 pt share card. Uses a fixed sRGB palette (not the dynamic Theme
/// semantics) so the image is identical in light mode, dark mode and headless tests.
///
/// Geometry guarantees relied on by tests: the outer 64 pt margin is solid
/// `Palette.bg`, and the panel's 40 pt inner padding contains only `Palette.panel`.
struct ScorecardCardView: View {
    let model: ScorecardCardModel

    static let size = ShareCardRenderer.pointSize
    static let outerMargin: CGFloat = 64
    static let innerPadding: CGFloat = 40

    typealias Palette = ShareCardPalette

    private var accent: Color { ScoreGrade.color(model.overallScore) }

    var body: some View {
        ZStack {
            Palette.bg

            VStack(alignment: .leading, spacing: 0) {
                Capsule()
                    .fill(LinearGradient(
                        colors: [accent, accent.opacity(0.25)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    .frame(height: 6)

                HStack(alignment: .top, spacing: 56) {
                    leftColumn
                        .frame(width: 430, alignment: .topLeading)
                    rightColumn
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(.top, 28)

                Spacer(minLength: 0)

                HStack {
                    Text(model.dateText)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Palette.textSecondary)
                    Spacer()
                    Text("Practiced with Landit")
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

    // MARK: Left column

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.headline)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)

            if let role = model.roleLine {
                Text(role)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            HStack(spacing: 8) {
                if !model.difficulty.isEmpty { pill(model.difficulty) }
                if let mode = model.modeLabel { pill(mode) }
            }

            HStack(alignment: .lastTextBaseline, spacing: 10) {
                Text("\(model.overallScore)")
                    .font(.system(size: 150, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                VStack(alignment: .leading, spacing: 2) {
                    Text("/100")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.textSecondary)
                    Text("Grade \(model.grade)")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(Palette.textPrimary)
                }
            }
        }
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Palette.border))
    }

    // MARK: Right column

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.dimensions.isEmpty {
                Text("No breakdown")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(model.dimensions, id: \.self) { dimension in
                    dimensionBar(dimension)
                }
            }

            if model.strength != nil || model.improvement != nil {
                VStack(alignment: .leading, spacing: 12) {
                    if let strength = model.strength {
                        note(strength, icon: "checkmark.circle.fill", tint: .landitGreen)
                    }
                    if let improvement = model.improvement {
                        note(improvement, icon: "arrow.up.right.circle.fill", tint: .landitYellow)
                    }
                }
                .padding(.top, 6)
            }
        }
    }

    private func dimensionBar(_ dimension: ScorecardCardModel.Dimension) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(dimension.name)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                Spacer()
                Text("\(dimension.score)")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(ScoreGrade.color(dimension.score))
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.border)
                    Capsule()
                        .fill(ScoreGrade.color(dimension.score))
                        .frame(width: proxy.size.width * CGFloat(dimension.score) / 100)
                }
            }
            .frame(height: 10)
        }
    }

    private func note(_ text: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 17))
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Previews

#if DEBUG
enum ScorecardPreviewFixtures {
    static func session(
        score: Int = 84,
        categories: String = """
        [{"category":"Technical","score":88,"feedback":""},\
        {"category":"Communication","score":79,"feedback":""},\
        {"category":"Problem Solving","score":91,"feedback":""},\
        {"category":"Cultural Fit","score":70,"feedback":""}]
        """,
        strengths: String = #"["Clear trade-off reasoning when choosing between queues and streams"]"#,
        weaknesses: String = #"["State capacity estimates before diving into components"]"#
    ) -> InterviewSession {
        InterviewSession(
            id: "preview", date: "2026-10-11T18:30:00Z", durationSeconds: 1800,
            interviewType: "system_design", difficulty: "senior", language: "English",
            overallScore: score, categoryScores: categories, strengths: strengths,
            weaknesses: weaknesses, suggestedAnswers: "[]", summary: "", transcript: "[]",
            jobDescription: "", resumeContext: "", aiProvider: "gemini", aiModel: "preview",
            mode: "audio_only"
        )
    }
}

#Preview("Populated") {
    ScorecardCardView(model: .make(
        session: ScorecardPreviewFixtures.session(),
        roleLabel: "Senior Backend Engineer · Example Co", hideRole: false
    ))
    .scaleEffect(0.5).frame(width: 600, height: 315)
}

#Preview("No breakdown") {
    ScorecardCardView(model: .make(
        session: ScorecardPreviewFixtures.session(categories: "[]"), roleLabel: nil, hideRole: false
    ))
    .scaleEffect(0.5).frame(width: 600, height: 315)
}

#Preview("Hidden role") {
    ScorecardCardView(model: .make(
        session: ScorecardPreviewFixtures.session(),
        roleLabel: "Senior Backend Engineer · Example Co", hideRole: true
    ))
    .scaleEffect(0.5).frame(width: 600, height: 315)
}

#Preview("Long role") {
    ScorecardCardView(model: .make(
        session: ScorecardPreviewFixtures.session(),
        roleLabel: "Principal Distributed Systems Engineer, Payments Infrastructure · A Very Long Company Name Incorporated",
        hideRole: false
    ))
    .scaleEffect(0.5).frame(width: 600, height: 315)
}

#Preview("Grade F") {
    ScorecardCardView(model: .make(
        session: ScorecardPreviewFixtures.session(score: 42), roleLabel: nil, hideRole: true
    ))
    .scaleEffect(0.5).frame(width: 600, height: 315)
}
#endif
