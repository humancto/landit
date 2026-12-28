import SwiftUI

@MainActor @Observable
final class SessionHistoryViewModel {
    var sessions: [InterviewSession] = []
    var selectedSession: InterviewSession?
    var isLoading = false
    var searchText: String = ""
    var recordings: [String: SessionRecording] = [:]  // keyed by sessionId
    var selectedRecording: SessionRecording?

    private var store: SessionStore?

    func setup(store: SessionStore) {
        self.store = store
    }

    func loadSessions() async {
        guard let store else { return }
        isLoading = true
        do {
            sessions = try await store.fetchAll(limit: 100)
        } catch {
            ToastManager.shared.show("Couldn't load interview sessions", style: .error)
        }
        isLoading = false
        await loadRecordings()
    }

    func loadRecordings() async {
        do {
            let all = try await RecordingStore.shared.fetchAll()
            var map: [String: SessionRecording] = [:]
            for r in all { map[r.sessionId] = r }
            recordings = map
        } catch {
            ToastManager.shared.show("Couldn't load recordings", style: .error)
        }
    }

    var selectedIds: Set<String> = []
    var isSelecting = false

    func deleteSession(_ id: String) async {
        guard let store else { return }
        do {
            try await store.delete(id: id)
        } catch {
            ToastManager.shared.show("Couldn't delete session: \(error.localizedDescription)", style: .error)
            return
        }
        // File cleanup is best-effort — orphan files are harmless
        if let rec = recordings[id] {
            try? await RecordingStore.shared.deleteWithFile(id: rec.id)
        }
        if selectedSession?.id == id { selectedSession = nil }
        selectedIds.remove(id)
        await loadSessions()
    }

    func deleteSelected() async {
        guard let store else { return }
        let ids = selectedIds
        var failed = 0
        for id in ids {
            do {
                try await store.delete(id: id)
                // File cleanup is best-effort
                if let rec = recordings[id] {
                    try? await RecordingStore.shared.deleteWithFile(id: rec.id)
                }
            } catch {
                failed += 1
            }
        }
        if failed > 0 {
            ToastManager.shared.show("Deleted \(ids.count - failed) of \(ids.count) sessions. \(failed) failed.", style: .error)
        }
        if let sel = selectedSession, ids.contains(sel.id) { selectedSession = nil }
        selectedIds.removeAll()
        isSelecting = false
        await loadSessions()
    }

    func toggleSelection(_ id: String) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    func selectAll() {
        selectedIds = Set(filteredSessions.map(\.id))
    }

    func deselectAll() {
        selectedIds.removeAll()
    }

    var filteredSessions: [InterviewSession] {
        guard !searchText.isEmpty else { return sessions }
        let q = searchText.lowercased()
        return sessions.filter { session in
            session.interviewType.lowercased().contains(q) ||
            session.difficulty.lowercased().contains(q) ||
            session.summary.lowercased().contains(q) ||
            // Also search recording labels and transcript
            (recordings[session.id].map { r in
                r.labels.lowercased().contains(q) || r.transcriptJSON.lowercased().contains(q)
            } ?? false)
        }
    }
}

struct SessionHistoryView: View {
    @State private var viewModel = SessionHistoryViewModel()
    let store: SessionStore

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Session History")
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()

                if viewModel.isSelecting {
                    // Selection toolbar
                    HStack(spacing: LanditSpacing.sm) {
                        Button {
                            if viewModel.selectedIds.count == viewModel.filteredSessions.count {
                                viewModel.deselectAll()
                            } else {
                                viewModel.selectAll()
                            }
                        } label: {
                            Text(viewModel.selectedIds.count == viewModel.filteredSessions.count ? "Deselect All" : "Select All")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.landitBlue)
                        }
                        .buttonStyle(.plain)

                        if !viewModel.selectedIds.isEmpty {
                            Button {
                                Task { await viewModel.deleteSelected() }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                    Text("Delete \(viewModel.selectedIds.count)")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .foregroundStyle(Color.landitRed)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.landitRed.opacity(0.1))
                                .cornerRadius(LanditRadius.sm)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            viewModel.isSelecting = false
                            viewModel.selectedIds.removeAll()
                        } label: {
                            Text("Done")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.landitBlue)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    HStack(spacing: LanditSpacing.md) {
                        if !viewModel.filteredSessions.isEmpty {
                            Button {
                                viewModel.isSelecting = true
                            } label: {
                                Text("Select")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                        Text("\(viewModel.filteredSessions.count) sessions")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                }
            }
            .padding(LanditSpacing.lg)

            // Search bar
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitTextTertiary)
                TextField("Search sessions, transcripts, tags...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextPrimary)
                if !viewModel.searchText.isEmpty {
                    Button { viewModel.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }
            .padding(LanditSpacing.sm)
            .background(Color.landitInput)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.bottom, LanditSpacing.sm)

            Divider().background(Color.landitBorder)

            if viewModel.filteredSessions.isEmpty {
                IllustratedEmptyState(
                    mascot: CatMascot(size: 120),
                    title: viewModel.searchText.isEmpty ? "No Sessions Yet" : "No Results",
                    message: viewModel.searchText.isEmpty
                        ? "Complete your first mock interview to see it here"
                        : "Try a different search term"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    // Card grid
                    ScrollView {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 240, maximum: 320), spacing: LanditSpacing.lg)],
                            spacing: LanditSpacing.lg
                        ) {
                            ForEach(viewModel.filteredSessions) { session in
                                sessionCard(session)
                            }
                        }
                        .padding(LanditSpacing.lg)
                    }

                    // Detail panel
                    if let session = viewModel.selectedSession {
                        Divider().background(Color.landitBorder)
                        SessionFeedbackView(session: session)
                            .frame(minWidth: 400, idealWidth: 460)
                    }
                }
            }
        }
        .background(Color.landitBg)
        .task {
            viewModel.setup(store: store)
            await viewModel.loadSessions()
        }
        .sheet(item: $viewModel.selectedRecording) { recording in
            RecordingPlaybackView(recording: recording, store: RecordingStore.shared)
                .frame(minWidth: 740, minHeight: 540)
        }
    }

    private func sessionCard(_ session: InterviewSession) -> some View {
        let isDetailSelected = viewModel.selectedSession?.id == session.id
        let isChecked = viewModel.selectedIds.contains(session.id)
        let recording = viewModel.recordings[session.id]

        return Button {
            if viewModel.isSelecting {
                viewModel.toggleSelection(session.id)
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    viewModel.selectedSession = isDetailSelected ? nil : session
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: LanditSpacing.md) {
                // Top row: checkbox/type icon + actions + score
                HStack {
                    if viewModel.isSelecting {
                        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18))
                            .foregroundStyle(isChecked ? Color.landitBlue : Color.landitTextTertiary)
                    }

                    Image(systemName: interviewTypeIcon(session.interviewType))
                        .font(.system(size: 18))
                        .foregroundStyle(interviewTypeColor(session.interviewType))
                        .frame(width: 32, height: 32)
                        .background(interviewTypeColor(session.interviewType).opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                    Spacer()

                    // Recording badge
                    if let rec = recording, !viewModel.isSelecting {
                        Button {
                            viewModel.selectedRecording = rec
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: recordingStatusIcon(rec.recordingStatus))
                                    .font(.system(size: 9))
                                Text(rec.recordingStatus == .complete ? rec.formattedDuration : rec.recordingStatus.rawValue.capitalized)
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundStyle(recordingStatusColor(rec.recordingStatus))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(recordingStatusColor(rec.recordingStatus).opacity(0.1))
                            .cornerRadius(LanditRadius.sm)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    // Trash icon (always visible, not just in select mode)
                    if !viewModel.isSelecting {
                        Button {
                            Task { await viewModel.deleteSession(session.id) }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.landitTextTertiary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Delete session")
                    }

                    VStack(spacing: 0) {
                        Text("\(session.overallScore)")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(sessionScoreColor(session.overallScore))
                        Text(sessionLetterGrade(session.overallScore))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                }

                // Title + metadata
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.interviewType.capitalized)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text(session.difficulty.capitalized)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(interviewTypeColor(session.interviewType))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(interviewTypeColor(session.interviewType).opacity(0.1))
                        .cornerRadius(4)
                }

                // Bottom row: date + duration
                HStack {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 10))
                        Text(String(session.date.prefix(10)))
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(Color.landitTextTertiary)
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.system(size: 10))
                        Text(formatDuration(session.durationSeconds))
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(Color.landitTextTertiary)
                }
            }
            .landitCard(padding: LanditSpacing.md)
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(viewModel.isSelecting
                        ? (isChecked ? Color.landitBlue : Color.clear)
                        : (isDetailSelected ? Color.landitBlue : Color.clear),
                        lineWidth: 2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let rec = recording {
                Button {
                    viewModel.selectedRecording = rec
                } label: {
                    Label("View Recording", systemImage: "play.circle")
                }
            }
            Button {
                viewModel.isSelecting = true
                viewModel.selectedIds.insert(session.id)
            } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            Button(role: .destructive) {
                Task { await viewModel.deleteSession(session.id) }
            } label: {
                Label("Delete Session", systemImage: "trash")
            }
        }
    }

    private func recordingStatusIcon(_ status: RecordingStatus) -> String {
        switch status {
        case .recording: return "record.circle"
        case .transcribing: return "waveform"
        case .analyzing: return "brain.head.profile"
        case .complete: return "play.circle.fill"
        case .failed: return "exclamationmark.triangle"
        }
    }

    private func recordingStatusColor(_ status: RecordingStatus) -> Color {
        switch status {
        case .recording: return .landitRed
        case .transcribing: return .landitYellow
        case .analyzing: return .landitBlue
        case .complete: return .landitGreen
        case .failed: return .landitRed
        }
    }

    private func interviewTypeIcon(_ type: String) -> String {
        switch type.lowercased() {
        case "behavioral": return "person.fill.questionmark"
        case "technical": return "chevron.left.forwardslash.chevron.right"
        case "system design": return "square.3.layers.3d"
        case "case study": return "doc.text.magnifyingglass"
        case "live": return "waveform"
        default: return "mic.fill"
        }
    }

    private func interviewTypeColor(_ type: String) -> Color {
        switch type.lowercased() {
        case "behavioral": return .landitBlue
        case "technical": return .landitPurple
        case "system design": return .landitOrange
        case "case study": return .landitGreen
        case "live": return .landitRed
        default: return .landitBlue
        }
    }

    private func sessionScoreColor(_ score: Int) -> Color {
        switch score {
        case 80...100: return .landitGreen
        case 60..<80: return .landitYellow
        default: return .landitRed
        }
    }

    private func sessionLetterGrade(_ score: Int) -> String {
        switch score {
        case 90...100: return "A"
        case 80..<90: return "B"
        case 70..<80: return "C"
        case 60..<70: return "D"
        default: return "F"
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        let m = seconds / 60
        let s = seconds % 60
        return s > 0 ? "\(m)m \(s)s" : "\(m)m"
    }
}

// MARK: - Session Feedback Detail

struct SessionFeedbackView: View {
    let session: InterviewSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                // Header with score
                HStack {
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        Text("\(session.interviewType.capitalized) Interview")
                            .font(.landitPageTitle)
                            .foregroundStyle(Color.landitTextPrimary)
                        Text("\(session.difficulty.capitalized) · \(session.language) · \(session.date.prefix(10))")
                            .font(.landitBody)
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                    Spacer()
                    VStack(spacing: 4) {
                        Text("\(session.overallScore)")
                            .font(.landitHeroNumber)
                            .foregroundStyle(ScoreGrade.color(session.overallScore))
                        Text(ScoreGrade.letter(session.overallScore))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                }

                ScorecardShareButtons(session: session)

                // Summary
                if !session.summary.isEmpty {
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        Text("Summary")
                            .font(.landitSectionHeader)
                            .foregroundStyle(Color.landitTextPrimary)
                        Text(session.summary)
                            .font(.landitBody)
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                    .landitCard()
                }

                // Category scores
                let categories = decodeCategories(session.categoryScores)
                if !categories.isEmpty {
                    VStack(alignment: .leading, spacing: LanditSpacing.md) {
                        Text("Category Breakdown")
                            .font(.landitSectionHeader)
                            .foregroundStyle(Color.landitTextPrimary)
                        ForEach(categories, id: \.category) { cat in
                            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                                HStack {
                                    Text(cat.category)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color.landitTextPrimary)
                                    Spacer()
                                    ScoreBadge(score: cat.score)
                                }
                                if !cat.feedback.isEmpty {
                                    Text(cat.feedback)
                                        .font(.landitCaption)
                                        .foregroundStyle(Color.landitTextSecondary)
                                }
                                ProgressView(value: Double(cat.score) / 100.0)
                                    .tint(ScoreGrade.color(cat.score))
                            }
                        }
                    }
                    .landitCard()
                }

                // Strengths & Weaknesses
                HStack(alignment: .top, spacing: LanditSpacing.lg) {
                    feedbackList(title: "Strengths", items: decodeStrings(session.strengths), icon: "checkmark.circle.fill", color: .landitGreen)
                    feedbackList(title: "Areas to Improve", items: decodeStrings(session.weaknesses), icon: "exclamationmark.triangle.fill", color: .landitYellow)
                }
            }
            .padding(LanditSpacing.xl)
        }
    }

    private func feedbackList(title: String, items: [String], icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            Text(title)
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)
            if items.isEmpty {
                Text("None noted")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            } else {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .top, spacing: LanditSpacing.xs) {
                        Image(systemName: icon)
                            .font(.system(size: 12))
                            .foregroundStyle(color)
                        Text(item)
                            .font(.landitBody)
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }

    private func decodeCategories(_ json: String) -> [CategoryScore] {
        guard let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([CategoryScore].self, from: data)) ?? []
    }

    private func decodeStrings(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }
}
