import SwiftUI

// MARK: - View Model

enum NoteSortOrder: String, CaseIterable {
    case updated, created, title, type
    var label: String {
        switch self {
        case .updated: return "Last edited"
        case .created: return "Date created"
        case .title: return "Title"
        case .type: return "Type"
        }
    }
    var icon: String {
        switch self {
        case .updated: return "clock.arrow.circlepath"
        case .created: return "calendar"
        case .title: return "textformat"
        case .type: return "tag"
        }
    }
}

enum SaveState {
    case idle, saving, saved
}

@MainActor @Observable
final class NotesViewModel {
    var notes: [PrepNote] = []
    var selectedId: String?
    var searchText: String = ""
    var typeFilter: PrepNoteType? = nil
    var isLoading = false
    var sortOrder: NoteSortOrder = .updated
    var pinnedIds: Set<String> = []
    var saveState: SaveState = .idle

    // Draft being edited — separate from persisted note so we can autosave
    // lazily without mutating the list on every keystroke.
    var draftTitle: String = ""
    var draftBody: String = ""
    var draftType: PrepNoteType = .general
    private var saveDebounceTask: Task<Void, Never>?
    private var savedIndicatorTask: Task<Void, Never>?
    private var isApplyingSelection = false

    private var store: PrepNoteStore?

    private static let pinnedKey = "landit.notes.pinned"

    private static func loadPinned() -> Set<String> {
        let arr = UserDefaults.standard.stringArray(forKey: pinnedKey) ?? []
        return Set(arr)
    }

    private func persistPinned() {
        UserDefaults.standard.set(Array(pinnedIds), forKey: Self.pinnedKey)
    }

    func togglePin(_ id: String) {
        if pinnedIds.contains(id) {
            pinnedIds.remove(id)
        } else {
            pinnedIds.insert(id)
        }
        persistPinned()
    }

    func setup(db: AppDatabase) {
        store = PrepNoteStore(database: db)
        pinnedIds = Self.loadPinned()
    }

    /// Resets search text and the note-type filter.
    func clearFilters() {
        searchText = ""
        typeFilter = nil
    }

    var filtered: [PrepNote] {
        var out = notes
        if let typeFilter {
            out = out.filter { $0.noteType == typeFilter.rawValue }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            out = out.filter {
                $0.content.lowercased().contains(q)
            }
        }
        // Sort
        out.sort { a, b in
            switch sortOrder {
            case .updated:
                return (a.updatedAt ?? "") > (b.updatedAt ?? "")
            case .created:
                return (a.createdAt ?? "") > (b.createdAt ?? "")
            case .title:
                return Self.previewTitle(a.content).localizedCaseInsensitiveCompare(Self.previewTitle(b.content)) == .orderedAscending
            case .type:
                return a.noteType < b.noteType
            }
        }
        // Pinned always floats to top
        let pinned = out.filter { pinnedIds.contains($0.id) }
        let unpinned = out.filter { !pinnedIds.contains($0.id) }
        return pinned + unpinned
    }

    var selectedNote: PrepNote? {
        guard let selectedId else { return nil }
        return notes.first { $0.id == selectedId }
    }

    func load() async {
        guard let store else { return }
        isLoading = true
        do {
            notes = try await store.fetchAll()
        } catch {
            ToastManager.shared.show("Couldn't load your notes", style: .error)
        }
        isLoading = false
        // Auto-select first note if nothing picked
        if selectedId == nil, let first = filtered.first {
            selectNote(first)
        } else if let id = selectedId, !notes.contains(where: { $0.id == id }) {
            selectedId = nil
            if let first = filtered.first { selectNote(first) }
        }
    }

    /// Load a note into the editor draft. Suppresses autosave while applying.
    func selectNote(_ note: PrepNote) {
        isApplyingSelection = true
        defer { isApplyingSelection = false }
        selectedId = note.id
        let (title, body) = Self.splitTitleAndBody(note.content)
        draftTitle = title
        draftBody = body
        draftType = PrepNoteType(rawValue: note.noteType) ?? .general
    }

    /// Create a new empty note and focus it.
    func createNew() async {
        guard let store else { return }
        let now = CachedFormatters.iso8601.string(from: Date())
        let note = PrepNote(
            id: UUID().uuidString,
            applicationId: "",
            noteType: PrepNoteType.general.rawValue,
            content: "Untitled\n\n",
            createdAt: now,
            updatedAt: now
        )
        do {
            try await store.save(note)
        } catch {
            print("[Notes] createNew failed: code \((error as NSError).code)")
            return
        }
        await load()
        selectedId = note.id
        if let fresh = notes.first(where: { $0.id == note.id }) {
            selectNote(fresh)
        }
    }

    /// Kick off a debounced save on text/type changes.
    func scheduleAutosave() {
        guard !isApplyingSelection else { return }
        saveState = .saving
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.saveDraft()
        }
    }

    /// User-triggered save (Cmd+S / Save button). Cancels any pending debounce
    /// and flushes the draft immediately.
    func saveDebounceCancelAndFlush() {
        saveDebounceTask?.cancel()
        Task { [weak self] in
            await self?.saveDraft()
        }
    }

    func saveDraft() async {
        guard let store, let id = selectedId else { return }
        saveState = .saving
        let trimmedTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let composed: String
        if trimmedTitle.isEmpty && draftBody.isEmpty {
            composed = ""
        } else if trimmedTitle.isEmpty {
            composed = draftBody
        } else {
            composed = "\(trimmedTitle)\n\n\(draftBody)"
        }
        let existing = notes.first { $0.id == id }
        let now = CachedFormatters.iso8601.string(from: Date())
        let note = PrepNote(
            id: id,
            applicationId: existing?.applicationId ?? "",
            noteType: draftType.rawValue,
            content: composed,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )
        // Explicit do/catch — silent try? hides FK and constraint failures.
        do {
            try await store.save(note)
        } catch {
            print("[Notes] saveDraft failed: code \((error as NSError).code)")
            saveState = .idle
            return
        }
        // Reload notes but keep selection pinned
        notes = (try? await store.fetchAll()) ?? notes
        withAnimation(.easeOut(duration: 0.2)) {
            saveState = .saved
        }
        // Fade back to idle after a moment
        savedIndicatorTask?.cancel()
        savedIndicatorTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.3)) {
                    self?.saveState = .idle
                }
            }
        }
    }

    func delete(_ id: String) async {
        guard let store else { return }
        do {
            try await store.delete(id: id)
        } catch {
            ToastManager.shared.show("Failed to delete note", style: .error)
        }
        if selectedId == id {
            selectedId = nil
            draftTitle = ""
            draftBody = ""
        }
        await load()
    }

    // MARK: - Helpers

    /// Split the stored `content` into (title, body). The first non-empty
    /// line becomes the title; everything after a blank line is the body.
    static func splitTitleAndBody(_ content: String) -> (String, String) {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        guard let firstIndex = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return ("", "")
        }
        let title = String(lines[firstIndex]).trimmingCharacters(in: .whitespaces)
        let rest = lines.dropFirst(firstIndex + 1)
            .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
        return (title, rest.joined(separator: "\n"))
    }

    /// Preview-friendly title (first line) for the list row.
    static func previewTitle(_ content: String) -> String {
        let (title, body) = splitTitleAndBody(content)
        if !title.isEmpty { return title }
        return String(body.prefix(40))
    }

    /// Snippet for list rows — first ~100 chars of the body.
    static func previewSnippet(_ content: String) -> String {
        let (_, body) = splitTitleAndBody(content)
        let cleaned = body
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return String(cleaned.prefix(120))
    }

    /// Word count of the current draft body.
    var draftWordCount: Int {
        draftBody.split { $0.isWhitespace || $0.isNewline }.count
    }

    /// Character count of the current draft body (excluding the title).
    var draftCharCount: Int {
        draftBody.count
    }

    /// Estimated reading time in minutes (225 wpm average).
    var draftReadingTime: Int {
        max(1, Int(ceil(Double(draftWordCount) / 225.0)))
    }
}
