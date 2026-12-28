import SwiftUI

extension CoverLetterView {
    // MARK: - Score results

    func scoreResultsSection(_ result: CoverLetterScoreResult) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.lg) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(scoreColor(result.score).opacity(0.15))
                        .frame(width: 26, height: 26)
                    Image(systemName: "chart.bar.doc.horizontal.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(scoreColor(result.score))
                }
                Text("AI Review")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
            }

            HStack(spacing: LanditSpacing.lg) {
                // Score circle
                ZStack {
                    Circle()
                        .stroke(Color.landitBorder, lineWidth: 6)
                        .frame(width: 110, height: 110)
                    Circle()
                        .trim(from: 0, to: CGFloat(result.score) / 100.0)
                        .stroke(
                            LinearGradient(
                                colors: [scoreColor(result.score), scoreColor(result.score).opacity(0.6)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round)
                        )
                        .frame(width: 110, height: 110)
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(result.score)")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(scoreColor(result.score))
                        Text("/ 100")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                }
                .padding(LanditSpacing.md)

                VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                    reviewSnippet(title: "Tone", body: result.toneAssessment, tint: .landitBlue)
                    reviewSnippet(title: "Relevance", body: result.relevanceToJob, tint: .landitPurple)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(LanditSpacing.md)
            .background(Color.landitCard)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(Color.landitBorder, lineWidth: 1)
            )

            HStack(alignment: .top, spacing: LanditSpacing.lg) {
                listSection("Strengths", items: result.strengths, icon: "checkmark.circle.fill", color: .landitGreen)
                listSection("Weaknesses", items: result.weaknesses, icon: "exclamationmark.triangle.fill", color: .landitYellow)
            }

            listSection("Suggestions", items: result.suggestions, icon: "lightbulb.fill", color: .landitBlue)
        }
        .padding(.top, LanditSpacing.md)
    }

    private func reviewSnippet(title: String, body: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 5, height: 5)
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(tint)
            }
            Text(body)
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func listSection(_ title: String, items: [String], icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            Text(title)
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: LanditSpacing.sm) {
                    Image(systemName: icon)
                        .font(.system(size: 12))
                        .foregroundStyle(color)
                        .frame(width: 16)
                    Text(item)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LanditSpacing.lg)
        .landitCard()
    }

    private func scoreColor(_ score: Int) -> Color {
        if score >= 80 { return Color.landitGreen }
        if score >= 60 { return Color.landitYellow }
        return Color.landitRed
    }
}
