import SwiftUI

/// A loading state with an animated mascot — more personality than a bare spinner.
/// Use for full-screen or section loading states.
struct MascotLoadingView<M: View>: View {
    let mascot: M
    var message: String = "Loading..."
    var size: CGFloat = 100
    @State private var appeared = false

    var body: some View {
        VStack(spacing: LanditSpacing.lg) {
            mascot
                .frame(width: size, height: size)
            VStack(spacing: LanditSpacing.xs) {
                ProgressView()
                    .controlSize(.small)
                Text(message)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.easeOut(duration: 0.3)) { appeared = true }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
    }
}
