import SwiftUI

struct SkeletonView: View {
    var width: CGFloat? = nil
    var height: CGFloat = 14
    @State private var isAnimating = false

    var body: some View {
        RoundedRectangle(cornerRadius: height / 3)
            .fill(Color.landitTextTertiary.opacity(0.15))
            .frame(width: width, height: height)
            .overlay(
                RoundedRectangle(cornerRadius: height / 3)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.clear,
                                Color.landitTextTertiary.opacity(0.08),
                                Color.clear,
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .offset(x: isAnimating ? 200 : -200)
            )
            .clipShape(RoundedRectangle(cornerRadius: height / 3))
            .onAppear {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: false)) {
                    isAnimating = true
                }
            }
    }
}

struct SkeletonCardView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            SkeletonView(width: 80, height: 10)
            SkeletonView(height: 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }
}

struct SkeletonRowView: View {
    var body: some View {
        HStack(spacing: LanditSpacing.md) {
            SkeletonView(width: 36, height: 36)
            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                SkeletonView(width: 180, height: 13)
                SkeletonView(width: 120, height: 11)
            }
            Spacer()
            SkeletonView(width: 50, height: 20)
        }
        .padding(.vertical, LanditSpacing.sm)
        .padding(.horizontal, LanditSpacing.md)
    }
}
