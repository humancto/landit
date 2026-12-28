import SwiftUI

// MARK: - Step 1: Welcome

struct WelcomeStepView: View {
    @State private var appeared = false

    var body: some View {
        VStack(spacing: LanditSpacing.xxl) {
            // App icon
            LanditLogo(size: 120)
                .shadow(color: Color.landitBlue.opacity(0.4), radius: 24, y: 8)
                .opacity(appeared ? 1 : 0)
                .scaleEffect(appeared ? 1 : 0.7)
                .animation(.spring(duration: 0.7, bounce: 0.35).delay(0.1), value: appeared)

            VStack(spacing: LanditSpacing.md) {
                Text("Welcome to Landit")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.landitTextPrimary)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
                    .animation(.easeOut(duration: 0.5).delay(0.25), value: appeared)

                Text("Your AI-powered career command center.\nDiscover jobs. Ace interviews. Track everything. Land it.")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.landitTextSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 8)
                    .animation(.easeOut(duration: 0.5).delay(0.38), value: appeared)
            }

            // Feature highlights
            HStack(spacing: LanditSpacing.lg) {
                featureChip(icon: "briefcase.fill",      label: "Job Discovery",  color: .landitBlue)
                featureChip(icon: "mic.fill",             label: "AI Interviews",  color: .landitPurple)
                featureChip(icon: "chart.bar.fill",       label: "Pipeline Track", color: .landitGreen)
            }
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 6)
            .animation(.easeOut(duration: 0.5).delay(0.5), value: appeared)
        }
        .padding(.horizontal, LanditSpacing.xxl)
        .onAppear { appeared = true }
    }

    private func featureChip(icon: String, label: String, color: Color) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.landitTextSecondary)
        }
        .padding(.horizontal, LanditSpacing.md)
        .padding(.vertical, LanditSpacing.sm)
        .background(color.opacity(0.1))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(color.opacity(0.25), lineWidth: 0.5))
    }
}
