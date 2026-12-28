import SwiftUI

// MARK: - Step 2: Profile Basics

struct ProfileStepView: View {
    @Bindable var vm: OnboardingViewModel
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xl) {
            OnboardingChrome.stepHeader(
                mascot: AnyView(DogMascot(size: 72, accent: .landitGreen)),
                title: "Tell us about you",
                subtitle: "We'll personalise your job matches and interview prep."
            )

            VStack(spacing: LanditSpacing.md) {
                HStack(spacing: LanditSpacing.md) {
                    OnboardingChrome.field("First Name *", text: $vm.firstName, placeholder: "Ada")
                    OnboardingChrome.field("Last Name", text: $vm.lastName, placeholder: "Lovelace")
                }

                OnboardingChrome.field("Email", text: $vm.email, placeholder: "ada@example.com")
                    .textContentType(.emailAddress)

                // Location typeahead — reuses Discovery's location picker
                LocationTypeaheadField(selectedLocations: Binding(
                    get: { vm.location.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n") },
                    set: { vm.location = $0.split(separator: "\n").map(String.init).joined(separator: ", ") }
                ))

                // Target roles typeahead — reuses Discovery's role picker
                OnboardingRoleTypeaheadField(selectedRoles: Binding(
                    get: { vm.targetRoles.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n") },
                    set: { vm.targetRoles = $0.split(separator: "\n").map(String.init).joined(separator: ", ") }
                ))
            }
            .landitCard()
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 10)
            .animation(.easeOut(duration: 0.45).delay(0.15), value: appeared)
        }
        .padding(.horizontal, LanditSpacing.xxl)
        .onAppear { appeared = true }
    }
}
