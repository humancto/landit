import SwiftUI

extension NotesView {
    // MARK: Editor

    var editorPane: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: LanditSpacing.md) {
                // Back to list
                Button {
                    Task {
                        await viewModel.saveDraft()
                        viewModel.selectedId = nil
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .bold))
                        Text("All Notes")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.landitTextSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.landitTextSecondary.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .keyboardShortcut(.escape, modifiers: [])
                .help("Back to note list (Esc)")

                Divider().frame(height: 16).background(Color.landitBorder)

                // Type picker
                Menu {
                    ForEach(PrepNoteType.allCases, id: \.rawValue) { type in
                        Button {
                            viewModel.draftType = type
                            viewModel.scheduleAutosave()
                        } label: {
                            Label(type.displayName, systemImage: type.icon)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.draftType.icon)
                            .font(.system(size: 10, weight: .semibold))
                        Text(viewModel.draftType.displayName)
                            .font(.system(size: 11, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(viewModel.draftType.tint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(viewModel.draftType.tint.opacity(0.12))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(viewModel.draftType.tint.opacity(0.3), lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Spacer()

                // Live save state indicator
                saveStateBadge
                    .transition(.opacity)

                // Explicit Save button — autosave runs in background, but
                // a visible button gives users the control they expect.
                Button {
                    viewModel.saveDebounceCancelAndFlush()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("Save")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(
                            colors: [Color.landitBlue, Color.landitPurple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(Capsule())
                    .shadow(color: Color.landitBlue.opacity(0.35), radius: 4, y: 1)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .keyboardShortcut("s", modifiers: .command)
                .help("Save now (⌘S)")
                .disabled(viewModel.selectedId == nil)

                // Stats
                HStack(spacing: 10) {
                    statChip(icon: "text.word.spacing", value: "\(viewModel.draftWordCount)", label: "words")
                    statChip(icon: "clock", value: "\(viewModel.draftReadingTime)", label: "min read")
                }

                Divider().frame(height: 16).background(Color.landitBorder)

                // Dictation mic — speak a note, transcript splices into body
                dictationButton

                // Pin toggle
                if let id = viewModel.selectedId {
                    let isPinned = viewModel.pinnedIds.contains(id)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.togglePin(id)
                        }
                    } label: {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isPinned ? Color.landitYellow : Color.landitTextSecondary)
                            .frame(width: 28, height: 28)
                            .background(isPinned ? Color.landitYellow.opacity(0.15) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .rotationEffect(.degrees(isPinned ? 45 : 0))
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .help(isPinned ? "Unpin note" : "Pin to top")
                }

                // Delete
                if let id = viewModel.selectedId {
                    Button {
                        Task { await viewModel.delete(id) }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.landitRed.opacity(0.8))
                            .frame(width: 28, height: 28)
                            .background(Color.landitRed.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .help("Delete note")
                }
            }
            .padding(.horizontal, LanditSpacing.xl)
            .padding(.vertical, LanditSpacing.md)
            .background(Color.landitBg)

            Divider().background(Color.landitBorder)

            // Body — single column writing pane
            writingPane
        }
        .background(Color.landitBg)
    }

    private var writingPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.md) {
                // Big title field — feels like a document
                TextField("Title", text: $viewModel.draftTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color.landitTextPrimary)
                    .onChange(of: viewModel.draftTitle) { _, _ in
                        viewModel.scheduleAutosave()
                    }

                if let date = viewModel.selectedNote?.updatedAt {
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.system(size: 9))
                        Text("Updated \(Self.relativeDate(date))")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(Color.landitTextTertiary)
                }

                Divider().background(Color.landitBorder.opacity(0.5))

                // Body — plain text editor, Markdown-friendly
                LanditTextEditor(text: $viewModel.draftBody, placeholder: "Start writing your note…\n\nSupports **bold**, *italic*, # headings, - lists, [[links]], and `code`.")
                    .frame(minHeight: 400)
                    .onChange(of: viewModel.draftBody) { _, _ in
                        viewModel.scheduleAutosave()
                    }
            }
            .padding(.horizontal, 56)  // generous document margins
            .padding(.vertical, LanditSpacing.xl)
            .frame(maxWidth: 800, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color.landitBg)
    }

    // MARK: Helper views

    @ViewBuilder
    private var saveStateBadge: some View {
        HStack(spacing: 5) {
            switch viewModel.saveState {
            case .idle:
                Circle()
                    .fill(Color.landitTextTertiary.opacity(0.5))
                    .frame(width: 5, height: 5)
                Text("Up to date")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.landitTextTertiary)
            case .saving:
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.6)
                    .frame(width: 10, height: 10)
                Text("Saving…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.landitTextSecondary)
            case .saved:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.landitGreen)
                Text("Saved")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.landitGreen)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(Color.landitCard.opacity(0.6))
        )
        .overlay(Capsule().stroke(Color.landitBorder.opacity(0.5), lineWidth: 0.5))
        .animation(.easeInOut(duration: 0.2), value: viewModel.saveState)
    }

    private func statChip(icon: String, value: String, label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.landitTextTertiary)
            Text(value)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.landitTextSecondary)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Color.landitTextTertiary)
        }
    }

    /// Speak-to-note button. While listening, the mic pulses with audio
    /// level. When stopped, the final transcript is appended to the body.
    @ViewBuilder
    private var dictationButton: some View {
        let dictation = DictationService.shared
        let isListening: Bool = {
            if case .listening = dictation.state { return true }
            return false
        }()
        Button {
            if isListening {
                dictation.stop()
            } else {
                Task {
                    await dictation.start { [weak viewModel] finalText in
                        guard let viewModel, !finalText.isEmpty else { return }
                        let separator = viewModel.draftBody.isEmpty ? "" : (viewModel.draftBody.hasSuffix("\n") ? "" : "\n")
                        viewModel.draftBody += separator + finalText
                        viewModel.scheduleAutosave()
                    }
                }
            }
        } label: {
            ZStack {
                // Breathing ring synced to audio level while listening
                if isListening {
                    Circle()
                        .stroke(Color.landitRed.opacity(0.35), lineWidth: 2)
                        .frame(width: 28, height: 28)
                        .scaleEffect(1.0 + CGFloat(dictation.audioLevel) * 0.4)
                        .opacity(0.6 + Double(dictation.audioLevel) * 0.4)
                }
                Image(systemName: isListening ? "mic.fill" : "mic")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isListening ? .white : Color.landitTextSecondary)
                    .frame(width: 28, height: 28)
                    .background(
                        Group {
                            if isListening {
                                LinearGradient(
                                    colors: [Color.landitRed, Color.landitOrange],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            } else {
                                Color.clear
                            }
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: isListening ? Color.landitRed.opacity(0.5) : .clear, radius: 5)
            }
            .animation(.easeInOut(duration: 0.15), value: isListening)
            .animation(.easeInOut(duration: 0.08), value: dictation.audioLevel)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .help(isListening ? "Stop dictation" : "Dictate note")
        .disabled(viewModel.selectedId == nil)
    }
}

// MARK: - Custom TextEditor with placeholder

/// Standard `TextEditor` with a dimmed placeholder overlay — SwiftUI still
/// doesn't ship one as of macOS 14, so we overlay a placeholder Text when
/// the binding is empty.
private struct LanditTextEditor: View {
    @Binding var text: String
    var placeholder: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.landitTextTertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .font(.system(size: 14))
                .foregroundStyle(Color.landitTextPrimary)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .padding(0)
        }
    }
}
