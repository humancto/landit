import SwiftUI

/// Settings section for interview recording preferences and storage management.
struct RecordingsSettingsSection: View {
    @State private var recordingCount: Int = 0
    @State private var totalSize: Int64 = 0
    @State private var isLoadingStats = false
    @State private var showDeleteAllConfirm = false

    // Recording enabled preference (mirrors LiveInterviewViewModel)
    @State private var recordingEnabled: Bool = UserDefaults.standard.object(forKey: UserDefaultsKey.recordingEnabled) as? Bool ?? true

    // Audio quality preference
    @State private var audioQuality: AudioQuality = AudioQuality(
        rawValue: UserDefaults.standard.string(forKey: UserDefaultsKey.audioQuality) ?? AudioQuality.standard.rawValue
    ) ?? .standard

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            // Header
            HStack {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.landitPurple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recordings")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Auto-record interviews for transcription and AI analysis.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextSecondary)
                }
                Spacer()
            }

            Divider().background(Color.landitBorder)

            // Auto-record toggle
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Record interviews automatically")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Audio is stored locally and never uploaded.")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()
                Toggle("", isOn: $recordingEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .onChange(of: recordingEnabled) { _, newValue in
                        UserDefaults.standard.set(newValue, forKey: UserDefaultsKey.recordingEnabled)
                    }
            }

            // Audio quality picker
            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text("Audio Quality")
                    .font(.landitLabel)
                    .foregroundStyle(Color.landitTextSecondary)
                Picker("Audio Quality", selection: $audioQuality) {
                    ForEach(AudioQuality.allCases, id: \.rawValue) { q in
                        Text(q.displayName).tag(q)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: audioQuality) { _, newValue in
                    UserDefaults.standard.set(newValue.rawValue, forKey: UserDefaultsKey.audioQuality)
                }
            }

            Divider().background(Color.landitBorder)

            // Storage stats
            HStack(spacing: LanditSpacing.xl) {
                VStack(alignment: .leading, spacing: 2) {
                    if isLoadingStats {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("\(recordingCount)")
                            .font(.landitHeroNumber)
                            .foregroundStyle(Color.landitTextPrimary)
                        Text("recordings")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    if !isLoadingStats {
                        Text(formatSize(totalSize))
                            .font(.landitHeroNumber)
                            .foregroundStyle(Color.landitTextPrimary)
                        Text("used")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                }

                Spacer()

                // Delete all
                if recordingCount > 0 {
                    Button {
                        showDeleteAllConfirm = true
                    } label: {
                        Label("Delete All Recordings", systemImage: "trash")
                    }
                    .buttonStyle(LanditSecondaryButtonStyle(color: .landitRed))
                }
            }

            Text("Recordings include AAC audio files, transcripts, and AI analysis. Deleting removes all data permanently.")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextTertiary)
        }
        .landitCard()
        .task { await loadStats() }
        .alert("Delete All Recordings", isPresented: $showDeleteAllConfirm) {
            Button("Delete All", role: .destructive) {
                Task { await deleteAllRecordings() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This will permanently delete \(recordingCount) recording\(recordingCount == 1 ? "" : "s") and all associated transcripts and analysis. This cannot be undone.")
        }
    }

    // MARK: - Actions

    private func loadStats() async {
        isLoadingStats = true
        async let count = (try? await RecordingStore.shared.count()) ?? 0
        async let size = (try? await RecordingStore.shared.totalRecordingSize()) ?? 0
        recordingCount = await count
        totalSize = await size
        isLoadingStats = false
    }

    private func deleteAllRecordings() async {
        do {
            try await RecordingStore.shared.deleteAllWithFiles()
            recordingCount = 0
            totalSize = 0
            ToastManager.shared.show("All recordings deleted", style: .success)
        } catch {
            ToastManager.shared.show("Could not delete recordings", style: .error)
        }
    }

    // MARK: - Helpers

    private func formatSize(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb < 1 {
            return String(format: "%.0f KB", mb * 1024)
        }
        return String(format: "%.1f MB", mb)
    }
}
