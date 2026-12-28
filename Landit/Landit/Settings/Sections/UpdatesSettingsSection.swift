import SwiftUI

/// Software update controls backed by `UpdateManager.shared`.
struct UpdatesSettingsSection: View {
    var body: some View {
        let updater = UpdateManager.shared
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Text("Updates")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                Button {
                    updater.checkForUpdates()
                } label: {
                    Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(LanditPrimaryButtonStyle())
                .disabled(!updater.canCheckForUpdates)
            }

            Toggle(
                "Automatically check for updates",
                isOn: Binding(
                    get: { updater.autoChecksEnabled },
                    set: { updater.configureAutoChecks(enabled: $0) }
                )
            )
            .font(.landitBody)
            .foregroundStyle(Color.landitTextPrimary)
            .toggleStyle(.switch)

            Text("Automatic checks are opt-in. Checking contacts humancto.com for signed updates. System profiles are disabled.")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextSecondary)

            if let lastCheck = updater.lastUpdateCheck {
                HStack(spacing: LanditSpacing.xs) {
                    Image(systemName: "clock")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextTertiary)
                    Text("Last checked \(lastCheck, style: .relative) ago")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
            } else {
                Text("No update check has run yet this session.")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
        .landitCard()
    }
}
