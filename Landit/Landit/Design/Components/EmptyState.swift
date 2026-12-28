import SwiftUI

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var action: (() -> Void)? = nil
    var actionLabel: String = "Get Started"
    @State private var appeared = false

    var body: some View {
        VStack(spacing: LanditSpacing.lg) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundStyle(Color.landitTextTertiary)
                .symbolEffect(.pulse, options: .repeating.speed(0.5))
            VStack(spacing: LanditSpacing.xs) {
                Text(title)
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Text(message)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            if let action {
                Button(actionLabel, action: action)
                    .buttonStyle(LanditPrimaryButtonStyle())
            }
        }
        .padding(LanditSpacing.xxl)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 8)
        .onAppear {
            withAnimation(.easeOut(duration: 0.4).delay(0.1)) {
                appeared = true
            }
        }
    }
}

struct LanditPrimaryButtonStyle: ButtonStyle {
    var color: Color = .landitBlue
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.actionInk)
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.vertical, LanditSpacing.sm)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .opacity(enabled ? 1 : 0.52)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
    }
}

struct LanditSecondaryButtonStyle: ButtonStyle {
    var color: Color = .landitBlue
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.vertical, LanditSpacing.sm)
            .background(color.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(color.opacity(0.3), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .opacity(enabled ? 1 : 0.52)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
    }
}

struct LanditGhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.landitTextSecondary)
            .padding(.horizontal, LanditSpacing.md)
            .padding(.vertical, LanditSpacing.xs)
            .background(configuration.isPressed ? Color.landitTextPrimary.opacity(0.06) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
