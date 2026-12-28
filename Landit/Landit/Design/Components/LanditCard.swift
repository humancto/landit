import SwiftUI

struct LanditCardModifier: ViewModifier {
    var padding: CGFloat = LanditSpacing.lg

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Color.landitCard)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.lg, style: .continuous)
                    .strokeBorder(Color.landitBorder.opacity(0.65), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.045), radius: 7, x: 0, y: 2)
            .shadow(color: Color.black.opacity(0.04), radius: 2, x: 0, y: 1)
    }
}

extension View {
    func landitCard(padding: CGFloat = LanditSpacing.lg) -> some View {
        modifier(LanditCardModifier(padding: padding))
    }
}
