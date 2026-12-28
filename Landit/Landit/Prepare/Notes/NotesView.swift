import SwiftUI

// MARK: - Main View

struct NotesView: View {
    @State var viewModel = NotesViewModel()

    var body: some View {
        Group {
            if viewModel.selectedId == nil {
                // LIST MODE — single column, full width
                listPane
            } else {
                // EDITOR MODE — single column, full width, with back button
                editorPane
            }
        }
        .background(Color.landitBg)
        .background(
            // Hidden ⌘N shortcut trigger (keyboard only — single visible entry
            // point is the toolbar "+" button in list mode)
            Button("") {
                Task { await viewModel.createNew() }
            }
            .keyboardShortcut("n", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
        )
        .task {
            viewModel.setup(db: AppDatabase.shared)
            await viewModel.load()
            // Don't auto-select on load — let user land on the list
            viewModel.selectedId = nil
        }
    }

    static func relativeDate(_ iso: String) -> String {
        let formatter = CachedFormatters.iso8601
        guard let date = formatter.date(from: iso) else { return String(iso.prefix(10)) }
        let interval = Date().timeIntervalSince(date)
        if interval < 60 { return "now" }
        if interval < 3600 { return "\(Int(interval / 60))m" }
        if interval < 86400 { return "\(Int(interval / 3600))h" }
        if interval < 604800 { return "\(Int(interval / 86400))d" }
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df.string(from: date)
    }
}
