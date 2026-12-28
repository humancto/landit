import SwiftUI

/// Settings section for video recording preferences and storage management.
struct VideoRecordingsSettingsSection: View {
    @State private var recordingCount: Int = 0
    @State private var totalSize: Int64 = 0
    @State private var isLoadingStats = false
    @State private var showDeleteAllConfirm = false

    // Video quality preference
    @State private var videoQuality: VideoQuality = VideoQuality(
        rawValue: UserDefaults.standard.string(forKey: UserDefaultsKey.videoQuality) ?? VideoQuality.hd720.rawValue
    ) ?? .hd720

    // Default recording mode preference
    @State private var defaultMode: VideoRecordingMode = VideoRecordingMode(
        rawValue: UserDefaults.standard.string(forKey: UserDefaultsKey.defaultRecordingMode) ?? VideoRecordingMode.cameraOnly.rawValue
    ) ?? .cameraOnly

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            // Header
            HStack {
                Image(systemName: "video.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.landitBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Video Recordings")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Configure video quality, default mode, and manage storage.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextSecondary)
                }
                Spacer()
            }

            Divider().background(Color.landitBorder)

            // Video quality picker
            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text("Camera Video Quality")
                    .font(.landitLabel)
                    .foregroundStyle(Color.landitTextSecondary)
                Picker("Video Quality", selection: $videoQuality) {
                    ForEach(VideoQuality.allCases, id: \.rawValue) { q in
                        Text(q.displayName).tag(q)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: videoQuality) { _, newValue in
                    UserDefaults.standard.set(newValue.rawValue, forKey: UserDefaultsKey.videoQuality)
                }
                Text("Applies to camera recordings only. Screen recordings always use 1080p.")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitTextTertiary)
            }

            // Default recording mode
            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text("Default Recording Mode")
                    .font(.landitLabel)
                    .foregroundStyle(Color.landitTextSecondary)
                Picker("Default Mode", selection: $defaultMode) {
                    ForEach(VideoRecordingMode.allCases, id: \.rawValue) { mode in
                        Label(mode.displayName, systemImage: mode.icon).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: defaultMode) { _, newValue in
                    UserDefaults.standard.set(newValue.rawValue, forKey: UserDefaultsKey.defaultRecordingMode)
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
                    if isLoadingStats {
                        ProgressView()
                            .controlSize(.small)
                    } else {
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
                        Label("Delete All", systemImage: "trash")
                    }
                    .buttonStyle(LanditSecondaryButtonStyle(color: .landitRed))
                }
            }

            Text("Video recordings include .mov files, thumbnails, transcripts, and AI analysis. Deleting removes all data permanently.")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextTertiary)
        }
        .landitCard()
        .task { await loadStats() }
        .alert("Delete All Video Recordings", isPresented: $showDeleteAllConfirm) {
            Button("Delete All", role: .destructive) {
                Task { await deleteAllRecordings() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This will permanently delete \(recordingCount) video recording\(recordingCount == 1 ? "" : "s") and all associated thumbnails, transcripts, and analysis. This cannot be undone.")
        }
    }

    // MARK: - Actions

    private func loadStats() async {
        isLoadingStats = true
        let count = (try? await VideoRecordingStore.shared.count()) ?? 0
        let size = (try? await VideoRecordingStore.shared.totalSize()) ?? 0
        recordingCount = count
        totalSize = size
        isLoadingStats = false
    }

    private func deleteAllRecordings() async {
        do {
            try await VideoRecordingStore.shared.deleteAllWithFiles()
            recordingCount = 0
            totalSize = 0
            ToastManager.shared.show("All video recordings deleted", style: .success)
        } catch {
            ToastManager.shared.show("Could not delete video recordings", style: .error)
        }
    }

    // MARK: - Helpers

    private func formatSize(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb >= 1024 {
            return String(format: "%.1f GB", mb / 1024)
        }
        if mb < 1 {
            return String(format: "%.0f KB", mb * 1024)
        }
        return String(format: "%.1f MB", mb)
    }
}
