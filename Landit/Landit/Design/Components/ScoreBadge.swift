import SwiftUI

struct ScoreBadge: View {
    let score: Int

    private var color: Color {
        switch score {
        case 80...100: return .landitGreen
        case 60..<80: return .landitYellow
        default: return .landitRed
        }
    }

    var body: some View {
        Text("\(score)")
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
            .contentTransition(.numericText())
            .accessibilityLabel("Match score: \(score) out of 100")
    }
}
