import SwiftUI

extension VideoLibraryView {
    // MARK: - Transcript Section

    @ViewBuilder
    func transcriptSection(_ recording: VideoRecording) -> some View {
        let segments = recording.decodedTranscript

        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack {
                Image(systemName: "text.quote")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextTertiary)
                Text("Transcript")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
            }

            if vm.isTranscribing {
                HStack(spacing: LanditSpacing.sm) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("Transcribing...")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .padding(LanditSpacing.md)
            } else if segments.isEmpty {
                // No transcript yet — show generate button
                VStack(spacing: LanditSpacing.sm) {
                    Text("No transcript available")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                    Button {
                        Task { await vm.generateTranscript(for: recording) }
                    } label: {
                        HStack(spacing: LanditSpacing.xs) {
                            Image(systemName: "waveform")
                            Text(recording.recordingStatus == .transcribed ? "Regenerate Transcript" : "Generate Transcript")
                        }
                        .font(.landitBody)
                    }
                    .buttonStyle(LanditSecondaryButtonStyle())
                    .disabled(recording.videoURL == nil)
                }
                .padding(LanditSpacing.sm)
            } else {
                // Show transcript segments as flat list (no nested ScrollView)
                LazyVStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    ForEach(segments) { segment in
                        Button {
                            vm.seekTarget = segment.startTime
                        } label: {
                            HStack(alignment: .top, spacing: LanditSpacing.sm) {
                                // Timestamp
                                Text(formatTimestamp(segment.startTime))
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color.landitBlue)
                                    .frame(width: 40, alignment: .trailing)

                                // Speaker badge
                                Text(segment.speaker == .user ? "You" : "AI")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(segment.speaker == .user ? Color.landitBlue : Color.landitPurple)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background((segment.speaker == .user ? Color.landitBlue : Color.landitPurple).opacity(0.1))
                                    .clipShape(Capsule())

                                // Text
                                Text(segment.text)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.landitTextPrimary)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(.vertical, LanditSpacing.xs)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                    }
                }

                // Regenerate option
                Button {
                    Task { await vm.generateTranscript(for: recording) }
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "arrow.clockwise")
                        Text("Regenerate")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .padding(.top, LanditSpacing.xs)
            }
        }
    }

    private func formatTimestamp(_ time: TimeInterval) -> String {
        let mins = Int(time) / 60
        let secs = Int(time) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
