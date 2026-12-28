import SwiftUI

/// Shared step chrome for onboarding, incl. FirstInterviewView.
enum OnboardingChrome {

    /// Standard step header used by every step except Welcome.
    static func stepHeader(mascot: AnyView, title: String, subtitle: String) -> some View {
        HStack(alignment: .center, spacing: LanditSpacing.xl) {
            mascot
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text(title)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.landitTextPrimary)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A labelled text field styled to match the Landit design system.
    static func field(
        _ label: String,
        text: Binding<String>,
        placeholder: String = ""
    ) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text(label)
                .font(.landitLabel)
                .foregroundStyle(Color.landitTextSecondary)
            TextField(placeholder.isEmpty ? label : placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .padding(LanditSpacing.md)
                .background(Color.landitInput)
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
                .overlay(
                    RoundedRectangle(cornerRadius: LanditRadius.md)
                        .stroke(Color.landitBorder.opacity(0.3), lineWidth: 0.5)
                )
        }
        .frame(maxWidth: .infinity)
    }
}
