import SwiftUI

extension VideoLibraryView {
    // MARK: - Actions Section

    @ViewBuilder
    func actionsSection(_ recording: VideoRecording) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextTertiary)
                Text("Actions")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
            }

            VStack(spacing: LanditSpacing.xs) {
                // Share
                ShareButtonView(recording: recording, vm: vm)
                    .disabled(recording.videoURL == nil)

                // Export MP4
                Button {
                    Task { await vm.exportAsMP4(recording) }
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        if vm.isExporting {
                            ProgressView()
                                .scaleEffect(0.6)
                                .frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "arrow.down.doc")
                                .frame(width: 14)
                        }
                        Text(vm.isExporting ? "Exporting..." : "Export as MP4")
                        Spacer()
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextSecondary)
                    .padding(.vertical, LanditSpacing.xs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .disabled(recording.videoURL == nil || vm.isExporting)

                // Copy Transcript
                Button {
                    vm.copyTranscript(recording)
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "doc.on.doc")
                            .frame(width: 14)
                        Text("Copy Transcript")
                        Spacer()
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextSecondary)
                    .padding(.vertical, LanditSpacing.xs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .disabled(recording.decodedTranscript.isEmpty || vm.isTranscribing)
            }
        }
    }
}

// MARK: - Share Button (NSViewRepresentable for anchor)

/// Wraps an NSButton that triggers NSSharingServicePicker anchored to itself.
private struct ShareButtonView: NSViewRepresentable {
    let recording: VideoRecording
    let vm: VideoLibraryViewModel

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(frame: .zero)
        button.title = "Share"
        button.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Share")
        button.imagePosition = .imageLeading
        button.bezelStyle = .recessed
        button.isBordered = false
        button.font = NSFont.systemFont(ofSize: 12)
        button.contentTintColor = NSColor.secondaryLabelColor
        button.target = context.coordinator
        button.action = #selector(Coordinator.share(_:))
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.recording = recording
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(recording: recording, vm: vm)
    }

    @MainActor
    class Coordinator: NSObject {
        var recording: VideoRecording
        let vm: VideoLibraryViewModel

        init(recording: VideoRecording, vm: VideoLibraryViewModel) {
            self.recording = recording
            self.vm = vm
        }

        @objc func share(_ sender: NSButton) {
            guard let videoURL = recording.videoURL else {
                ToastManager.shared.show("Video file not found", style: .error)
                return
            }
            let picker = NSSharingServicePicker(items: [videoURL])
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }
}
