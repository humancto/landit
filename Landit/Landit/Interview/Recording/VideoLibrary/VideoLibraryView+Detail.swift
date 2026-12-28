import SwiftUI

extension VideoLibraryView {
    // MARK: - Detail Panel

    var detailPanel: some View {
        ScrollView {
            if let recording = vm.selectedRecording {
                VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                    // Player
                    if let videoURL = recording.videoURL {
                        VideoPlayerContainer(url: videoURL, seekTarget: $vm.seekTarget)
                    } else {
                        RoundedRectangle(cornerRadius: LanditRadius.sm)
                            .fill(Color.black)
                            .frame(height: 180)
                            .overlay {
                                VStack(spacing: LanditSpacing.sm) {
                                    Image(systemName: "exclamationmark.triangle")
                                        .font(.system(size: 24))
                                    Text("Video file not found")
                                        .font(.landitCaption)
                                }
                                .foregroundStyle(Color.landitTextTertiary)
                            }
                    }

                    // Title
                    Text(recording.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)

                    // Metadata grid
                    VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                        metadataRow(icon: recording.recordingMode.icon, label: "Mode", value: recording.recordingMode.displayName)
                        metadataRow(icon: "calendar", label: "Date", value: formattedDate(recording.createdAt))
                        metadataRow(icon: "clock", label: "Duration", value: recording.formattedDuration)
                        metadataRow(icon: "internaldrive", label: "Size", value: recording.formattedFileSize)

                        metadataRow(icon: "circle.fill", label: "Status", value: recording.recordingStatus.displayName)

                        if !recording.tagList.isEmpty {
                            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                                HStack(spacing: LanditSpacing.xs) {
                                    Image(systemName: "tag")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.landitTextTertiary)
                                        .frame(width: 16)
                                    Text("Tags")
                                        .font(.landitCaption)
                                        .foregroundStyle(Color.landitTextTertiary)
                                }
                                HStack(spacing: LanditSpacing.xs) {
                                    ForEach(recording.tagList, id: \.self) { tag in
                                        Text(tag)
                                            .font(.system(size: 10, weight: .medium))
                                            .padding(.horizontal, LanditSpacing.xs)
                                            .padding(.vertical, 2)
                                            .background(Color.landitBlue.opacity(0.1))
                                            .foregroundStyle(Color.landitBlue)
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }

                        // Application link
                        applicationLinkRow(recording)
                    }

                    Divider().opacity(0.3)

                    // Transcript section
                    transcriptSection(recording)

                    // Analysis section
                    if !recording.decodedTranscript.isEmpty {
                        Divider().opacity(0.3)
                        analysisSection(recording)
                    }

                    // Actions section
                    Divider().opacity(0.3)
                    actionsSection(recording)

                    Spacer()

                    // Delete button
                    Button {
                        vm.recordingPendingDeletion = recording
                    } label: {
                        HStack(spacing: LanditSpacing.xs) {
                            Image(systemName: "trash")
                            Text("Delete Recording")
                        }
                        .font(.landitBody)
                        .foregroundStyle(Color.landitRed)
                    }
                    .buttonStyle(LanditGhostButtonStyle())
                }
                .padding(LanditSpacing.lg)
            }
        }
        .frame(minWidth: 320, maxWidth: 320)
    }

    // MARK: - Application Link Row

    @ViewBuilder
    private func applicationLinkRow(_ recording: VideoRecording) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "briefcase")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
                    .frame(width: 16)
                Text("Application")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
                    .frame(width: 60, alignment: .leading)

                if let appId = recording.applicationId {
                    // Linked — show name or "Loading..."
                    ApplicationNameLabel(appId: appId, vm: vm)
                    Spacer()
                    Button {
                        Task { await vm.unlinkApplication(from: recording) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                } else {
                    // Not linked — show link button
                    Button {
                        vm.showApplicationPicker = true
                    } label: {
                        HStack(spacing: LanditSpacing.xs) {
                            Image(systemName: "link")
                            Text("Link")
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitBlue)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }

            // Inline picker
            if vm.showApplicationPicker && recording.applicationId == nil {
                VStack(spacing: LanditSpacing.xs) {
                    TextField("Search applications...", text: $vm.applicationSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .padding(LanditSpacing.xs)
                        .background(Color.landitCard)
                        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                        .onChange(of: vm.applicationSearchQuery) {
                            vm.searchApplications()
                        }

                    if !vm.applicationSearchResults.isEmpty {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(vm.applicationSearchResults) { app in
                                    Button {
                                        Task { await vm.linkApplication(app.id, to: recording) }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(app.title)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Color.landitTextPrimary)
                                                .lineLimit(1)
                                            Text(app.company)
                                                .font(.system(size: 10))
                                                .foregroundStyle(Color.landitTextSecondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, LanditSpacing.xs)
                                        .padding(.vertical, LanditSpacing.xs)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .contentShape(Rectangle())
                                    Divider().opacity(0.2)
                                }
                            }
                        }
                        .frame(maxHeight: 200)
                        .background(Color.landitCard)
                        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                    } else if !vm.applicationSearchQuery.isEmpty {
                        Text("No applications found")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.landitTextTertiary)
                            .padding(LanditSpacing.xs)
                    }

                    Button {
                        vm.showApplicationPicker = false
                        vm.applicationSearchQuery = ""
                        vm.applicationSearchResults = []
                    } label: {
                        Text("Cancel")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private func metadataRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(Color.landitTextTertiary)
                .frame(width: 16)
            Text(label)
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextTertiary)
                .frame(width: 60, alignment: .leading)
            Text(value)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
        }
    }
}

// MARK: - Application Name Label

/// Async label that resolves application name from cache or DB.
private struct ApplicationNameLabel: View {
    let appId: String
    let vm: VideoLibraryViewModel
    @State private var name: String?

    var body: some View {
        Group {
            if let name {
                Text(name)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextPrimary)
                    .lineLimit(1)
            } else {
                Text("Loading...")
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
        .task(id: appId) {
            name = await vm.resolvedApplicationName(for: appId)
        }
    }
}
