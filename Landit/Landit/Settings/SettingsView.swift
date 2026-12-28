import SwiftUI

struct SettingsView: View {
    @Bindable private var viewModel = SettingsViewModel.shared
    @State private var category = Category.profile

    @State private var showCloud = false

    private enum Category: String, CaseIterable {
        case profile = "Profile", ai = "AI", automation = "Automation", data = "Data & recordings", about = "About"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Text("Settings").font(.largeTitle.bold())
                Spacer()
                if viewModel.showSaved {
                    Label("Saved", systemImage: "checkmark").foregroundStyle(Color.landitGreen)
                }
            }
            Picker("Settings section", selection: $category) {
                ForEach(Category.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented).labelsHidden()

            ScrollView {
                VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                    switch category {
                    case .profile:
                        ProfileSettingsSection()
                    case .ai:
                        LocalAISettingsSection()
                        DisclosureGroup(isExpanded: $showCloud) {
                            if showCloud {
                                AIProvidersSettingsSection()
                                    .padding(.top, LanditSpacing.md)
                                    .task {
                                        if !viewModel.keychainStatusLoaded { viewModel.loadKeyStatuses() }
                                    }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Label("Cloud providers & API keys", systemImage: "cloud")
                                    .font(.headline)
                                Text("Optional for text. Live voice and video interviews require a Gemini key.")
                                    .font(.callout).foregroundStyle(Color.landitTextSecondary)
                            }
                        }
                        .landitCard()
                    case .automation:
                        AutomationSettingsSection()
                        NotificationsSettingsSection()
                    case .data:
                        DataExportSettingsSection()
                        DataBackupSettingsSection()
                        RecordingsSettingsSection()
                        VideoRecordingsSettingsSection()
                    case .about:
                        UpdatesSettingsSection()
                        DiagnosticsSettingsSection()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, LanditSpacing.sm)
            }
            .id(category)
        }
        .padding(LanditSpacing.xl)
        .background(Color.landitBg)
        .task { await viewModel.loadProfile() }
    }
}
