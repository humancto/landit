import SwiftUI

extension NotesView {
    // MARK: List pane (single column)

    var listPane: some View {
        VStack(spacing: 0) {
            // Unified header with New Note as single creation entry point
            HStack(spacing: LanditSpacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(
                            LinearGradient(
                                colors: [Color.landitBlue, Color.landitPurple],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                        .shadow(color: Color.landitBlue.opacity(0.35), radius: 6, y: 2)
                    Image(systemName: "note.text")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Notes")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("\(viewModel.notes.count) \(viewModel.notes.count == 1 ? "note" : "notes")\(viewModel.pinnedIds.isEmpty ? "" : " · \(viewModel.pinnedIds.count) pinned")")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()

                // Sort menu
                Menu {
                    ForEach(NoteSortOrder.allCases, id: \.rawValue) { order in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                viewModel.sortOrder = order
                            }
                        } label: {
                            Label(order.label, systemImage: viewModel.sortOrder == order ? "checkmark" : order.icon)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                        Text(viewModel.sortOrder.label)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color.landitTextSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.landitTextSecondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                // SINGLE New Note creation entry point
                Button {
                    Task { await viewModel.createNew() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 11, weight: .bold))
                        Text("New Note")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        LinearGradient(
                            colors: [Color.landitBlue, Color.landitPurple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .shadow(color: Color.landitBlue.opacity(0.35), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .help("New note (⌘N)")
            }
            .padding(.horizontal, LanditSpacing.xl)
            .padding(.top, LanditSpacing.xl)
            .padding(.bottom, LanditSpacing.md)

            // Search + type filter row
            HStack(spacing: LanditSpacing.md) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextTertiary)
                    TextField("Search notes", text: $viewModel.searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.landitTextPrimary)
                    if !viewModel.searchText.isEmpty {
                        Button {
                            viewModel.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.landitTextTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.landitInput)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: 400)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        typeChip(nil, label: "All")
                        ForEach(PrepNoteType.allCases, id: \.rawValue) { type in
                            typeChip(type, label: type.displayName)
                        }
                    }
                }

                Spacer()
            }
            .padding(.horizontal, LanditSpacing.xl)
            .padding(.bottom, LanditSpacing.md)

            Divider().background(Color.landitBorder)

            // Notes list — single column, full width
            if viewModel.filtered.isEmpty {
                if viewModel.notes.isEmpty {
                    EmptyState(
                        icon: "note.text",
                        title: "No Notes Yet",
                        message: "Capture interview prep, recruiter calls, and research in one place.",
                        action: { Task { await viewModel.createNew() } },
                        actionLabel: "New Note"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyState(
                        icon: "magnifyingglass",
                        title: "No Matches",
                        message: "No notes match your search or type filter.",
                        action: { viewModel.clearFilters() },
                        actionLabel: "Clear Filters"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(viewModel.filtered) { note in
                            noteRow(note)
                                .onTapGesture {
                                    viewModel.selectNote(note)
                                }
                                .contextMenu {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            viewModel.togglePin(note.id)
                                        }
                                    } label: {
                                        if viewModel.pinnedIds.contains(note.id) {
                                            Label("Unpin", systemImage: "pin.slash")
                                        } else {
                                            Label("Pin to top", systemImage: "pin")
                                        }
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        Task { await viewModel.delete(note.id) }
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .padding(LanditSpacing.xl)
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
    }

    private func typeChip(_ type: PrepNoteType?, label: String) -> some View {
        let isSelected = viewModel.typeFilter == type
        let tint: Color = type?.tint ?? .landitBlue
        return Button {
            viewModel.typeFilter = type
        } label: {
            HStack(spacing: 4) {
                if let type {
                    Image(systemName: type.icon)
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(isSelected ? Color.white : tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(isSelected ? tint : tint.opacity(0.12))
            .clipShape(Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func noteRow(_ note: PrepNote) -> some View {
        let isSelected = viewModel.selectedId == note.id
        let isPinned = viewModel.pinnedIds.contains(note.id)
        let type = PrepNoteType(rawValue: note.noteType) ?? .general
        return HStack(spacing: 8) {
            // Leading selection accent bar
            RoundedRectangle(cornerRadius: 1.5)
                .fill(isSelected ? type.tint : Color.clear)
                .frame(width: 3)
                .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(type.tint)
                        .frame(width: 6, height: 6)
                    Text(NotesViewModel.previewTitle(note.content).isEmpty ? "Untitled" : NotesViewModel.previewTitle(note.content))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                        .lineLimit(1)
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color.landitYellow)
                            .rotationEffect(.degrees(45))
                    }
                    Spacer()
                    if let date = note.updatedAt {
                        Text(Self.relativeDate(date))
                            .font(.system(size: 9))
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                }
                let snippet = NotesViewModel.previewSnippet(note.content)
                if !snippet.isEmpty {
                    Text(snippet)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? type.tint.opacity(0.12) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? type.tint.opacity(0.35) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}
