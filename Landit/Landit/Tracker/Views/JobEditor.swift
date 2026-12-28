import SwiftUI

extension ApplicationStatus {
    var trackerLabel: String {
        switch self {
        case .discovered: return "Inbox"
        case .matched: return "Shortlist"
        default: return displayName
        }
    }

    var actionTitle: String {
        switch self {
        case .matched: return "Shortlist"
        case .applied: return "Mark applied"
        case .interviewing: return "Move to interview"
        case .offer: return "Mark offer"
        case .withdrawn: return "Mark withdrawn"
        case .rejected: return "Mark rejected"
        case .archived: return "Archive"
        case .skipped: return "Skip"
        case .ignored: return "Ignore"
        case .discovered: return "Back to inbox"
        case .failed: return displayName
        }
    }
}

struct EmployerMark: View {
    let name: String
    var body: some View {
        let letters = name.split(whereSeparator: \.isWhitespace).compactMap { $0.first { $0.isLetter || $0.isNumber } }.prefix(2)
        let colors: [Color] = [.routeAccent, .landitGreen, .landitBlue, .landitOrange, .landitPurple]
        let tint = colors[name.utf8.reduce(0) { ($0 + Int($1)) % colors.count }]
        Text(String(letters).uppercased()).font(.callout.weight(.semibold)).foregroundStyle(tint)
            .lineLimit(1).minimumScaleFactor(0.7).frame(width: 36, height: 36)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct AddJobSheet: View {
    let store: ApplicationStore
    let onSaved: (String) -> Void
    @State private var draft = ManualOpportunity()
    @State private var errorMessage: String?
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingTitle: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add a job").font(.title.bold())
            Text("Track a role from a referral, a company site or a conversation.")
                .foregroundStyle(Color.landitTextSecondary)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow { Text("Role"); TextField("Job title", text: $draft.role).focused($editingTitle) }
                GridRow { Text("Company"); TextField("Employer", text: $draft.company) }
                GridRow { Text("Location"); TextField("Optional", text: $draft.location) }
                GridRow { Text("Job link"); TextField("Public HTTPS link, optional", text: $draft.link) }
                GridRow {
                    Text("Stage")
                    Picker("Stage", selection: $draft.stage) {
                        ForEach(ManualOpportunity.stages, id: \.self) { Text($0.trackerLabel).tag($0) }
                    }.labelsHidden()
                }
            }
            .textFieldStyle(.roundedBorder)
            if draft.stage == .applied {
                Text("Records today as the application date and schedules a follow-up in a week.")
                    .font(.callout).foregroundStyle(Color.landitTextSecondary)
            }
            Text("Notes").font(.headline)
            TextEditor(text: $draft.notes).font(.body).frame(height: 78).border(Color.landitBorder)
            if let errorMessage { Text(errorMessage).foregroundStyle(Color.landitRed) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add job") {
                    guard !saving else { return }
                    saving = true
                    Task {
                        do {
                            let id = try await store.addManual(draft)
                            dismiss()
                            onSaved(id)
                        } catch {
                            errorMessage = (error as? TrackingError)?.localizedDescription ?? "Couldn’t save this job. Try again."
                            saving = false
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          draft.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24).frame(width: 490).disabled(saving).interactiveDismissDisabled(saving)
        .onAppear { editingTitle = true }
    }
}

struct TrackingEditor: View {
    let original: Application
    let store: ApplicationStore
    @State private var notes: String
    @State private var enabled: Bool
    @State private var date: Date
    @State private var saving = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(original: Application, store: ApplicationStore) {
        self.original = original
        self.store = store
        let existing = original.followUpDate.flatMap(CachedFormatters.iso8601.date(from:))
        _notes = State(initialValue: original.notes)
        _enabled = State(initialValue: existing != nil)
        _date = State(initialValue: existing ?? Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original.cleanTitle).font(.title2.bold()).lineLimit(2)
            Text(original.cleanCompany).foregroundStyle(Color.landitTextSecondary)
            Text("My notes").font(.headline)
            TextEditor(text: $notes).font(.body).frame(height: 140).border(Color.landitBorder)
            if original.status == "applied" || original.status == "interviewing" {
                Toggle("Schedule a follow-up", isOn: $enabled)
                if enabled { DatePicker("Follow up on", selection: $date) }
            }
            if let problem { Text(problem).foregroundStyle(Color.landitRed) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save changes") {
                    saving = true
                    Task {
                        do {
                            try await store.updateTracking(original: original, notes: notes, followUp: enabled ? date : nil)
                            dismiss()
                        } catch {
                            problem = (error as? TrackingError)?.localizedDescription ?? "Couldn’t save your changes. Try again."
                            saving = false
                        }
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 410).padding(24).disabled(saving).interactiveDismissDisabled(saving)
    }
}
