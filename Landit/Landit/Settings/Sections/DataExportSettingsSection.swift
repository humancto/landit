import SwiftUI

/// JSON/CSV export and JSON import.
struct DataExportSettingsSection: View {
    @Bindable private var viewModel = SettingsViewModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("Data")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)
            Text("Export applications to CSV or save applications, contacts, offers and interviews as JSON. JSON imports support up to \(DataExporter.maxImportRecords) records. Himalayas listings are excluded from these exports. Use Backups to restore the full local database.")
                .font(.landitBody)
                .foregroundStyle(Color.landitTextSecondary)

            HStack(spacing: LanditSpacing.md) {
                Button {
                    Task { await viewModel.exportJSON() }
                } label: {
                    Label("Export JSON", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(LanditSecondaryButtonStyle())

                Button {
                    Task { await viewModel.exportCSV() }
                } label: {
                    Label("Export CSV", systemImage: "tablecells")
                }
                .buttonStyle(LanditSecondaryButtonStyle())

                Button {
                    Task { await viewModel.importJSON() }
                } label: {
                    Label("Import JSON", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(LanditSecondaryButtonStyle(color: .landitGreen))
            }

            if !viewModel.statusMessage.isEmpty {
                Text(viewModel.statusMessage)
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextSecondary)
            }
        }
        .landitCard()
    }
}
