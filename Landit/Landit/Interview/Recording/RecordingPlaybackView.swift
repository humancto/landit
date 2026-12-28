import SwiftUI
import AVFoundation
import os

// MARK: - Playback ViewModel

@MainActor @Observable
final class RecordingPlaybackViewModel {
    // MARK: State
    var recording: SessionRecording
    var isPlaying = false
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 1
    var isScrubbing = false
    var showCaptions = true
    var selectedKeyMoment: KeyMoment?
    var isDeleting = false
    var showDeleteConfirm = false

    // MARK: Derived
    var activeSegmentId: String? {
        transcript.last(where: { $0.startTime <= currentTime })?.id
    }

    var transcript: [TranscriptSegment] {
        recording.decodedTranscript
    }

    var analysis: SessionAnalysis? {
        recording.decodedAnalysis
    }

    // MARK: Private
    private var player: AVAudioPlayer?
    private var displayLink: Timer?
    private let logger = Logger(subsystem: "com.landit.app", category: "RecordingPlaybackViewModel")

    init(recording: SessionRecording) {
        self.recording = recording
    }

    // MARK: - Playback Controls

    func setupPlayer() {
        guard let url = self.recording.audioURL,
              FileManager.default.fileExists(atPath: url.path) else {
            logger.warning("Audio file not found: \(self.recording.audioPath)")
            return
        }
        do {
            player = try AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
            duration = player?.duration ?? Double(recording.duration)
        } catch {
            logger.error("Could not create AVAudioPlayer: \(error)")
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            stopDisplayLink()
            isPlaying = false
        } else {
            player.play()
            startDisplayLink()
            isPlaying = true
        }
    }

    func seek(to time: TimeInterval) {
        player?.currentTime = time
        currentTime = time
        if isPlaying {
            player?.play()
        }
    }

    func jumpToMoment(_ moment: KeyMoment) {
        selectedKeyMoment = moment
        seek(to: moment.timestamp)
    }

    func skipForward() {
        seek(to: min(currentTime + 15, duration))
    }

    func skipBackward() {
        seek(to: max(currentTime - 15, 0))
    }

    // MARK: - Delete

    func deleteRecording(store: RecordingStore, dismiss: @escaping () -> Void) {
        isDeleting = true
        let id = recording.id
        Task {
            do {
                try await store.deleteWithFile(id: id)
                dismiss()
            } catch {
                ToastManager.shared.show("Could not delete recording", style: .error)
            }
            isDeleting = false
        }
    }

    // MARK: - Display Link

    private func startDisplayLink() {
        stopDisplayLink()
        displayLink = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player else { return }
                if !self.isScrubbing {
                    self.currentTime = player.currentTime
                }
                if !player.isPlaying {
                    self.isPlaying = false
                    self.stopDisplayLink()
                }
            }
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    func cleanup() {
        stopDisplayLink()
        player?.stop()
    }

    // MARK: - Helpers

    var formattedCurrentTime: String { formatTime(currentTime) }
    var formattedDuration: String { formatTime(duration) }

    private func formatTime(_ t: TimeInterval) -> String {
        let total = Int(t)
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - RecordingPlaybackView

struct RecordingPlaybackView: View {
    let recording: SessionRecording
    let store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: RecordingPlaybackViewModel

    init(recording: SessionRecording, store: RecordingStore) {
        self.recording = recording
        self.store = store
        self._viewModel = State(initialValue: RecordingPlaybackViewModel(recording: recording))
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left panel: transcript + player controls
            VStack(spacing: 0) {
                headerBar
                Divider().background(Color.landitBorder)
                playerControls
                Divider().background(Color.landitBorder)
                transcriptPanel
            }
            .frame(minWidth: 440)

            // Right panel: analysis
            if let analysis = viewModel.analysis {
                Divider().background(Color.landitBorder)
                analysisPanel(analysis)
                    .frame(width: 360)
            }
        }
        .frame(minWidth: 680, minHeight: 520)
        .background(Color.landitBg)
        .onAppear { viewModel.setupPlayer() }
        .onDisappear { viewModel.cleanup() }
        .alert("Delete Recording", isPresented: $viewModel.showDeleteConfirm) {
            Button("Delete", role: .destructive) {
                viewModel.deleteRecording(store: store, dismiss: { dismiss() })
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This will permanently delete the audio file and all transcript data. This cannot be undone.")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: LanditSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording Playback")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                HStack(spacing: LanditSpacing.sm) {
                    statusChip(recording.recordingStatus)
                    Text(recording.formattedDuration)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                    Text("·")
                        .foregroundStyle(Color.landitTextTertiary)
                    Text(recording.formattedFileSize)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
            }

            Spacer()

            // Captions toggle
            Button {
                viewModel.showCaptions.toggle()
            } label: {
                Label(
                    viewModel.showCaptions ? "CC On" : "CC Off",
                    systemImage: viewModel.showCaptions ? "captions.bubble.fill" : "captions.bubble"
                )
                .font(.landitCaption)
                .foregroundStyle(viewModel.showCaptions ? Color.landitBlue : Color.landitTextTertiary)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())

            // Delete
            Button {
                viewModel.showDeleteConfirm = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitRed)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .disabled(viewModel.isDeleting)
        }
        .padding(.horizontal, LanditSpacing.lg)
        .padding(.vertical, LanditSpacing.md)
    }

    // MARK: - Player Controls

    private var playerControls: some View {
        VStack(spacing: LanditSpacing.sm) {
            // Scrub bar
            scrubBar

            // Buttons row
            HStack(spacing: LanditSpacing.xl) {
                Button {
                    viewModel.skipBackward()
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                Button {
                    viewModel.togglePlayPause()
                } label: {
                    Image(systemName: viewModel.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.landitBlue)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                Button {
                    viewModel.skipForward()
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(LanditSpacing.md)
        .background(Color.landitCard)
    }

    private var scrubBar: some View {
        VStack(spacing: LanditSpacing.xs) {
            // Key moment markers overlaid on a custom track
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Track background
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.landitBorder)
                        .frame(height: 4)

                    // Played portion
                    let progress = viewModel.duration > 0
                        ? viewModel.currentTime / viewModel.duration : 0
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.landitBlue)
                        .frame(width: CGFloat(progress) * geo.size.width, height: 4)

                    // Key moment markers
                    if let analysis = viewModel.analysis {
                        ForEach(analysis.keyMoments) { moment in
                            let x = viewModel.duration > 0
                                ? CGFloat(moment.timestamp / viewModel.duration) * geo.size.width : 0
                            Circle()
                                .fill(Color.landitYellow)
                                .frame(width: 8, height: 8)
                                .offset(x: x - 4, y: -2)
                        }
                    }

                    // Scrub gesture overlay
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    viewModel.isScrubbing = true
                                    let fraction = max(0, min(1, value.location.x / geo.size.width))
                                    viewModel.currentTime = fraction * viewModel.duration
                                }
                                .onEnded { value in
                                    let fraction = max(0, min(1, value.location.x / geo.size.width))
                                    viewModel.seek(to: fraction * viewModel.duration)
                                    viewModel.isScrubbing = false
                                }
                        )
                }
                .frame(height: 8)
            }
            .frame(height: 8)

            // Time labels
            HStack {
                Text(viewModel.formattedCurrentTime)
                    .font(.landitMono)
                    .foregroundStyle(Color.landitTextTertiary)
                Spacer()
                Text(viewModel.formattedDuration)
                    .font(.landitMono)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
    }

    // MARK: - Transcript Panel

    private var transcriptPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: LanditSpacing.sm) {
                    ForEach(viewModel.transcript) { segment in
                        transcriptRow(segment)
                            .id(segment.id)
                    }
                }
                .padding(LanditSpacing.md)
            }
            .onChange(of: viewModel.activeSegmentId) { _, newId in
                if let id = newId {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }

    private func transcriptRow(_ segment: TranscriptSegment) -> some View {
        let isActive = viewModel.activeSegmentId == segment.id
        let isUser = segment.speaker == .user

        return HStack(alignment: .top, spacing: LanditSpacing.sm) {
            // Speaker avatar
            ZStack {
                Circle()
                    .fill(isUser ? Color.landitBlue.opacity(0.15) : Color.landitPurple.opacity(0.15))
                    .frame(width: 28, height: 28)
                Text(isUser ? "Y" : "AI")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isUser ? Color.landitBlue : Color.landitPurple)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: LanditSpacing.xs) {
                    Text(isUser ? "You" : "Interviewer")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isUser ? Color.landitBlue : Color.landitPurple)
                    Text(formatTimestamp(segment.startTime))
                        .font(.landitMono)
                        .foregroundStyle(Color.landitTextTertiary)
                }

                if viewModel.showCaptions || !isActive {
                    Text(segment.text)
                        .font(.landitBody)
                        .foregroundStyle(isActive ? Color.landitTextPrimary : Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()
        }
        .padding(.horizontal, LanditSpacing.sm)
        .padding(.vertical, LanditSpacing.xs)
        .background(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .fill(isActive ? Color.landitBlue.opacity(0.06) : Color.clear)
        )
        .onTapGesture {
            viewModel.seek(to: segment.startTime)
        }
    }

    // MARK: - Analysis Panel

    private func analysisPanel(_ analysis: SessionAnalysis) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                // Score header
                scoreHeader(analysis)

                // Summary
                if !analysis.summary.isEmpty {
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        sectionLabel("Summary")
                        Text(analysis.summary)
                            .font(.landitBody)
                            .foregroundStyle(Color.landitTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .landitCard()
                }

                // Labels (searchable chips)
                if !analysis.labels.isEmpty {
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        sectionLabel("Tags")
                        FlexWrap {
                            ForEach(analysis.labels, id: \.self) { label in
                                labelChip(label)
                            }
                        }
                    }
                    .landitCard()
                }

                // Key Moments
                if !analysis.keyMoments.isEmpty {
                    VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                        sectionLabel("Key Moments")
                        ForEach(analysis.keyMoments) { moment in
                            keyMomentRow(moment)
                        }
                    }
                    .landitCard()
                }

                // Strengths + Improvements
                if !analysis.strengths.isEmpty || !analysis.improvements.isEmpty {
                    HStack(alignment: .top, spacing: LanditSpacing.sm) {
                        feedbackList("Strengths", items: analysis.strengths, icon: "checkmark.circle.fill", color: .landitGreen)
                        feedbackList("To Improve", items: analysis.improvements, icon: "arrow.up.circle.fill", color: .landitYellow)
                    }
                }

                // Answer Scores
                if !analysis.answerScores.isEmpty {
                    VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                        sectionLabel("Answer Scores")
                        ForEach(analysis.answerScores) { score in
                            answerScoreRow(score)
                        }
                    }
                    .landitCard()
                }
            }
            .padding(LanditSpacing.md)
        }
        .background(Color.landitBg)
    }

    private func scoreHeader(_ analysis: SessionAnalysis) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Analysis")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Text(recording.createdAt.prefix(10))
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
            Spacer()
            VStack(spacing: 0) {
                Text("\(analysis.overallScore)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(ScoreGrade.color(analysis.overallScore))
                Text(ScoreGrade.letter(analysis.overallScore))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
        .landitCard()
    }

    private func keyMomentRow(_ moment: KeyMoment) -> some View {
        Button {
            viewModel.jumpToMoment(moment)
        } label: {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitYellow)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(moment.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.landitTextPrimary)
                        Spacer()
                        Text(formatTimestamp(moment.timestamp))
                            .font(.landitMono)
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                    Text(moment.assessment)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Image(systemName: "play.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitBlue.opacity(0.7))
            }
            .padding(.vertical, LanditSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func answerScoreRow(_ score: AnswerScore) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            HStack {
                Text(score.question)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.landitTextPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text("\(score.score)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(ScoreGrade.color(score.score))
            }
            HStack(spacing: LanditSpacing.xs) {
                Text(score.category)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitBlue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.landitBlue.opacity(0.1))
                    .cornerRadius(3)
                Spacer()
            }
            if !score.feedback.isEmpty {
                Text(score.feedback)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ProgressView(value: Double(score.score) / 100.0)
                .tint(ScoreGrade.color(score.score))
        }
        .padding(.vertical, LanditSpacing.xs)
    }

    private func feedbackList(_ title: String, items: [String], icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            sectionLabel(title)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: LanditSpacing.xs) {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundStyle(color)
                    Text(item)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }

    private func labelChip(_ label: String) -> some View {
        Text(label)
            .font(.landitCaption)
            .foregroundStyle(Color.landitPurple)
            .padding(.horizontal, LanditSpacing.sm)
            .padding(.vertical, LanditSpacing.xs)
            .background(Color.landitPurple.opacity(0.1))
            .cornerRadius(LanditRadius.sm)
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.sm)
                    .stroke(Color.landitPurple.opacity(0.25), lineWidth: 0.5)
            )
    }

    private func statusChip(_ status: RecordingStatus) -> some View {
        let (color, icon): (Color, String) = {
            switch status {
            case .recording: return (.landitRed, "record.circle")
            case .transcribing: return (.landitYellow, "waveform")
            case .analyzing: return (.landitBlue, "brain.head.profile")
            case .complete: return (.landitGreen, "checkmark.circle.fill")
            case .failed: return (.landitRed, "exclamationmark.triangle.fill")
            }
        }()
        return HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9))
            Text(status.rawValue.capitalized).font(.landitCaption)
        }
        .foregroundStyle(color)
        .padding(.horizontal, LanditSpacing.xs)
        .padding(.vertical, 2)
        .background(color.opacity(0.1))
        .cornerRadius(LanditRadius.sm)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.landitLabel)
            .foregroundStyle(Color.landitTextTertiary)
            .textCase(.uppercase)
    }

    // MARK: - Helpers

    private func formatTimestamp(_ t: TimeInterval) -> String {
        let total = Int(t)
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - FlexWrap layout (simple horizontal wrapping)

/// Horizontal wrapping layout for chip rows.
/// Uses a simple flow-layout approach compatible with SwiftUI.
private struct FlexWrap<Content: View>: View {
    let content: Content
    let spacing: CGFloat

    init(spacing: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        // Wrap in a simple lazy VStack for chips — true flow layout would
        // require a custom Layout. Using HStack with wrapping is not available
        // in SwiftUI, so we fall back to the standard wrapping container.
        _VariadicView.Tree(FlexLayout(spacing: spacing)) {
            content
        }
    }
}

private struct FlexLayout: _VariadicView_UnaryViewRoot {
    let spacing: CGFloat

    @ViewBuilder
    func body(children: _VariadicView.Children) -> some View {
        let rows = buildRows(children: children)
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(rows.indices, id: \.self) { rowIndex in
                HStack(spacing: spacing) {
                    ForEach(rows[rowIndex].indices, id: \.self) { cellIndex in
                        rows[rowIndex][cellIndex]
                    }
                }
            }
        }
    }

    private func buildRows(children: _VariadicView.Children) -> [[_VariadicView.Children.Element]] {
        // Without layout size info we arrange in rows of 4
        let perRow = 4
        var rows: [[_VariadicView.Children.Element]] = []
        var current: [_VariadicView.Children.Element] = []
        for child in children {
            current.append(child)
            if current.count == perRow {
                rows.append(current)
                current = []
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }
}
