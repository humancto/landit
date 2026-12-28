import SwiftUI

// MARK: - View

/// Grid-based video library with detail panel.
struct VideoLibraryView: View {
    @Bindable var vm = VideoLibraryViewModel.shared

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: LanditSpacing.md)]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.3)

            if vm.recordings.isEmpty && !vm.isLoading {
                emptyState
            } else {
                HStack(spacing: 0) {
                    gridPanel
                    if vm.selectedRecording != nil {
                        Divider().opacity(0.3)
                        detailPanel
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.landitBg)
        .onAppear {
            Task { await vm.loadRecordings() }
        }
        .alert(
            "Delete Recording",
            isPresented: Binding(
                get: { vm.recordingPendingDeletion != nil },
                set: { if !$0 { vm.recordingPendingDeletion = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                vm.recordingPendingDeletion = nil
            }
            Button("Delete", role: .destructive) {
                if let recording = vm.recordingPendingDeletion {
                    Task { await vm.deleteRecording(recording) }
                }
            }
        } message: {
            if let recording = vm.recordingPendingDeletion {
                Text("Are you sure you want to delete \"\(recording.title)\"? This cannot be undone.")
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: LanditSpacing.md) {
            Text("Video Library")
                .font(.landitPageTitle)
                .foregroundStyle(Color.landitTextPrimary)

            Spacer()

            // Search
            HStack(spacing: LanditSpacing.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextTertiary)
                TextField("Search recordings", text: $vm.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.landitBody)
                    .frame(width: 180)
            }
            .padding(.horizontal, LanditSpacing.sm)
            .padding(.vertical, LanditSpacing.xs)
            .background(Color.landitCard)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))

            // Application filter chip
            if vm.filterApplicationId != nil {
                Button {
                    vm.clearApplicationFilter()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "briefcase")
                            .font(.system(size: 9))
                        Text("Filtered")
                            .font(.system(size: 10, weight: .medium))
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(Color.landitBlue)
                    .padding(.horizontal, LanditSpacing.xs)
                    .padding(.vertical, 3)
                    .background(Color.landitBlue.opacity(0.1))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
            }

            // Count badge
            Text("\(vm.filteredRecordings.count) recording\(vm.filteredRecordings.count == 1 ? "" : "s")")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextTertiary)
        }
        .padding(.horizontal, LanditSpacing.lg)
        .padding(.vertical, LanditSpacing.md)
    }

    // MARK: - Grid Panel

    private var gridPanel: some View {
        ScrollView {
            if vm.filteredRecordings.isEmpty && !vm.searchQuery.isEmpty {
                VStack(spacing: LanditSpacing.md) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32))
                        .foregroundStyle(Color.landitTextTertiary)
                    Text("No matching recordings")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
                .padding(.top, LanditSpacing.xxl)
            } else {
                LazyVGrid(columns: columns, spacing: LanditSpacing.md) {
                    ForEach(vm.filteredRecordings) { recording in
                        recordingCard(recording)
                    }
                }
                .padding(LanditSpacing.lg)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Recording Card

    private func recordingCard(_ recording: VideoRecording) -> some View {
        Button {
            vm.selectedRecording = recording
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // Thumbnail
                thumbnailView(recording)
                    .frame(height: 130)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))

                // Info
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text(recording.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.landitTextPrimary)
                        .lineLimit(1)

                    HStack(spacing: LanditSpacing.sm) {
                        // Duration
                        HStack(spacing: 3) {
                            Image(systemName: "clock")
                                .font(.system(size: 10))
                            Text(recording.formattedDuration)
                                .font(.system(size: 11))
                        }
                        .foregroundStyle(Color.landitTextTertiary)

                        Spacer()

                        // Date
                        Text(formattedDate(recording.createdAt))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.landitTextTertiary)
                    }

                    // Mode badge
                    HStack(spacing: 3) {
                        Image(systemName: recording.recordingMode.icon)
                            .font(.system(size: 9))
                        Text(recording.recordingMode.displayName)
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(Color.landitTextSecondary)
                }
                .padding(.horizontal, LanditSpacing.sm)
                .padding(.vertical, LanditSpacing.sm)
            }
            .background(vm.selectedRecording?.id == recording.id ? Color.landitBlue.opacity(0.08) : Color.landitCard)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(
                        vm.selectedRecording?.id == recording.id ? Color.landitBlue.opacity(0.5) : Color.landitBorder.opacity(0.5),
                        lineWidth: vm.selectedRecording?.id == recording.id ? 1.5 : 0.5
                    )
            )
            .shadow(color: Color.black.opacity(0.08), radius: 4, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    // MARK: - Thumbnail

    private func thumbnailView(_ recording: VideoRecording) -> some View {
        ThumbnailCard(recording: recording)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: LanditSpacing.lg) {
            Spacer()
            EmptyState(
                icon: "play.rectangle.on.rectangle",
                title: "No Recordings Yet",
                message: "Record your first practice session in the Recording Studio.",
                action: {
                    AppState.shared.selectedSection = .record
                },
                actionLabel: "Go to Studio"
            )
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private static let isoFormatter = CachedFormatters.iso8601
    private static let displayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    func formattedDate(_ iso: String) -> String {
        guard let date = Self.isoFormatter.date(from: iso) else { return iso }
        return Self.displayFormatter.string(from: date)
    }
}

// MARK: - Async Thumbnail Card

/// Loads thumbnail asynchronously to avoid blocking the main thread in LazyVGrid.
private struct ThumbnailCard: View {
    let recording: VideoRecording
    @State private var nsImage: NSImage?

    var body: some View {
        Group {
            if let nsImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                // Placeholder with mode-specific icon
                ZStack {
                    Color.black.opacity(0.8)
                    VStack(spacing: LanditSpacing.xs) {
                        Image(systemName: recording.recordingMode.icon)
                            .font(.system(size: 28))
                            .foregroundStyle(Color.landitTextTertiary)
                        Text(recording.recordingMode.displayName)
                            .font(.system(size: 10))
                            .foregroundStyle(Color.landitTextTertiary.opacity(0.7))
                    }
                }
            }
        }
        .task(id: recording.thumbnailPath) {
            guard let url = recording.thumbnailURL else { return }
            // Read bytes off-main; NSImage is not Sendable on older SDKs, so build it on MainActor.
            let data = await Task.detached(priority: .utility) {
                try? Data(contentsOf: url)
            }.value
            nsImage = data.flatMap { NSImage(data: $0) }
        }
    }
}
