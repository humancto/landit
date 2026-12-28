import SwiftUI

/// Name, contact, role, work authorization, target roles and skills.
struct ProfileSettingsSection: View {
    @Bindable private var viewModel = SettingsViewModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("Profile")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)

            HStack(spacing: LanditSpacing.md) {
                settingsField("First Name", text: $viewModel.firstName)
                settingsField("Last Name", text: $viewModel.lastName)
            }
            HStack(spacing: LanditSpacing.md) {
                settingsField("Email", text: $viewModel.email)
                settingsField("Location", text: $viewModel.location)
            }
            settingsField("Current Role", text: $viewModel.currentRole)

            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text("Work Authorization")
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextSecondary)
                Picker("Work Authorization", selection: $viewModel.workAuthorization) {
                    ForEach(WorkAuthorization.allCases, id: \.rawValue) { auth in
                        Text(auth.displayName).tag(auth)
                    }
                }
                .pickerStyle(.menu).labelsHidden()
                if viewModel.workAuthorization.needsSponsorship {
                    Text("Jobs that explicitly say 'no sponsorship' will be filtered out during discovery.")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitYellow)
                }
            }

            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text("Target Roles (one per line)")
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextSecondary)
                TextEditor(text: $viewModel.targetRoles)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextPrimary)
                    .frame(height: 60)
                    .padding(4)
                    .background(Color.landitInput)
                    .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                    .overlay(RoundedRectangle(cornerRadius: LanditRadius.sm).stroke(Color.landitBorder))
            }

            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text("Skills (one per line)")
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextSecondary)
                TextEditor(text: $viewModel.skills)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextPrimary)
                    .frame(height: 60)
                    .padding(4)
                    .background(Color.landitInput)
                    .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                    .overlay(RoundedRectangle(cornerRadius: LanditRadius.sm).stroke(Color.landitBorder))
            }

            HStack(spacing: LanditSpacing.md) {
                Button("Save Profile") {
                    Task { await viewModel.saveProfile() }
                }
                .buttonStyle(LanditPrimaryButtonStyle())

            }
        }
        .landitCard()
    }

    private func settingsField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text(label)
                .font(.landitLabel)
                .foregroundStyle(Color.landitTextSecondary)
            TextField("", text: text).accessibilityLabel(label)
                .textFieldStyle(.plain)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .padding(LanditSpacing.sm)
                .background(Color.landitInput)
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                .overlay(
                    RoundedRectangle(cornerRadius: LanditRadius.sm)
                        .stroke(Color.landitBorder, lineWidth: 1)
                )
        }
    }
}
