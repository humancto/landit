import SwiftUI

// MARK: - Sample data toggle

/// "Start with sample data" (KIN-18). Shown on the last onboarding step.
struct OnboardingSampleDataToggle: View {
    @Bindable var vm: OnboardingViewModel

    var body: some View {
        HStack(alignment: .top, spacing: LanditSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Start with sample data")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Text("Fictional jobs, contacts and an interview so you can explore. Remove any time from Cleanup.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("Start with sample data", isOn: $vm.seedSampleData)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(LanditSpacing.md)
        .background(Color.landitCard)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(Color.landitBorder.opacity(0.4), lineWidth: 0.5)
        )
    }
}
