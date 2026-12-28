import SwiftUI

struct StatCard: View {
    let value: String
    let label: String
    var indicator: Color = .landitGreen
    var icon: String? = nil
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack(spacing: LanditSpacing.xs) {
                Circle()
                    .fill(indicator)
                    .frame(width: 6, height: 6)
                if let icon {
                    Image(systemName: icon)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Text(label)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
            }
            Text(value)
                .font(.landitHeroNumber)
                .foregroundStyle(Color.landitTextPrimary)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
        .scaleEffect(isHovered ? 1.02 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityElement(children: .combine)
    }
}
