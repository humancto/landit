import SwiftUI

/// Sheet that drafts a follow-up email for a specific application, lets the
/// user pick a tone / edit the copy / regenerate, then opens it in Gmail.
/// Self-healing:
///   - If the LLM fails, a clean template draft is shown instead.
///   - If the DB save fails, the draft still opens in Gmail — we never let
///     a persistence hiccup block the user from sending.
///   - All async ops are wrapped in do/catch with logging, no crashes.
@MainActor @Observable
final class FollowUpDraftViewModel {
    let application: Application
    var draft: FollowUpDraft?
    var subject: String = ""
    var body: String = ""
    var selectedTone: FollowUpAttempt.Tone = .polite
    var recipientEmail: String = ""
    var isGenerating = false
    var errorMessage: String?

    private let service = FollowUpDraftService()
    private let attemptStore: FollowUpAttemptStore
    private var currentAttemptId: String?

    init(application: Application, attemptStore: FollowUpAttemptStore) {
        self.application = application
        self.attemptStore = attemptStore
    }

    var daysSinceApplied: Int {
        guard let appliedAt = application.appliedAt,
              let date = CachedFormatters.iso8601.date(from: appliedAt) else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0)
    }

    var draftSourceLabel: String {
        switch draft?.source {
        case .llm(let provider): return "Drafted by \(provider.capitalized)"
        case .template:          return application.isHimalayas ? "Local template · Himalayas" : "Local template"
        case .none:              return ""
        }
    }

    func generate() async {
        isGenerating = true
        errorMessage = nil
        defer { isGenerating = false }

        let firstName = (try? await ProfileStore(database: AppDatabase.shared).fetch()?.firstName) ?? ""

        let result = await service.generate(
            application: application,
            tone: selectedTone,
            daysSinceApplied: daysSinceApplied,
            userFirstName: firstName
        )
        draft = result
        subject = result.subject
        body = result.body

        // Persist the draft so we can track the attempt in the DB.
        // Self-healing: a save failure just means we won't have history —
        // the user can still send the email.
        let attempt = FollowUpAttempt.new(
            applicationId: application.id,
            company: application.company,
            role: application.title,
            tone: selectedTone,
            subject: result.subject,
            body: result.body,
            recipientEmail: recipientEmail,
            aiProvider: {
                if case .llm(let p) = result.source { return p }
                return ""
            }(),
            aiModel: ""
        )
        do {
            try await attemptStore.save(attempt)
            currentAttemptId = attempt.id
        } catch {
            ToastManager.shared.show("Couldn't save follow-up draft — your progress may not persist", style: .warning)
            // Still keep the id so subsequent open/send calls don't crash;
            // they'll just no-op since the row doesn't exist.
            currentAttemptId = attempt.id
        }
    }

    func regenerate() async {
        draft = nil
        await generate()
    }

    /// Open the draft in Gmail and mark it as opened. Returns true if opened.
    func openInGmail() async -> Bool {
        // Sync the (possibly edited) text back into the DB before opening.
        if let id = currentAttemptId {
            do {
                try await attemptStore.save(
                    FollowUpAttempt(
                        id: id,
                        applicationId: application.id,
                        company: application.company,
                        role: application.title,
                        tone: selectedTone.rawValue,
                        subject: subject,
                        body: body,
                        recipientEmail: recipientEmail,
                        status: FollowUpAttempt.Status.drafted.rawValue,
                        draftedAt: CachedFormatters.iso8601.string(from: Date()),
                        openedAt: nil,
                        confirmedSentAt: nil,
                        userConfirmed: false,
                        aiProvider: {
                            if case .llm(let p) = draft?.source { return p }
                            return ""
                        }(),
                        aiModel: ""
                    )
                )
                await attemptStore.markOpened(id: id)
            } catch {
                print("[FollowUpDraftViewModel] pre-open save failed: code \((error as NSError).code)")
                // Proceed anyway — the Gmail open is the important part.
            }
        }

        let opened = GmailComposer.open(
            to: recipientEmail,
            subject: subject,
            body: body
        )
        if !opened {
            errorMessage = "Couldn't open Gmail. Copy the text above and paste it into your mail client."
        }
        return opened
    }

    var pendingAttemptId: String? { currentAttemptId }
}

struct FollowUpDraftSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: FollowUpDraftViewModel
    var onOpened: (String) -> Void  // called with attempt id after Gmail opens

    init(
        application: Application,
        attemptStore: FollowUpAttemptStore,
        onOpened: @escaping (String) -> Void
    ) {
        self._viewModel = State(initialValue: FollowUpDraftViewModel(
            application: application,
            attemptStore: attemptStore
        ))
        self.onOpened = onOpened
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().background(Color.landitBorder)
            content
            Divider().background(Color.landitBorder)
            footer
        }
        .frame(width: 620, height: 640)
        .background(Color.landitBg)
        .task {
            if viewModel.draft == nil {
                await viewModel.generate()
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: LanditSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(
                        LinearGradient(
                            colors: [Color.landitOrange, Color.landitRed],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 40, height: 40)
                Image(systemName: "paperplane.fill")
                    .foregroundStyle(.white)
                    .font(.system(size: 16, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Draft Follow-Up")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Text("\(viewModel.application.title) at \(viewModel.application.company)")
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextSecondary)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.landitTextTertiary)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
        }
        .padding(LanditSpacing.lg)
    }

    // MARK: - Content

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                tonePicker
                recipientField
                subjectField
                bodyField
                if let error = viewModel.errorMessage {
                    errorBanner(error)
                }
            }
            .padding(LanditSpacing.lg)
        }
    }

    private var tonePicker: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            Text("Tone")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextSecondary)
            HStack(spacing: LanditSpacing.sm) {
                ForEach(FollowUpAttempt.Tone.allCases, id: \.self) { tone in
                    toneChip(tone)
                }
            }
            if !viewModel.draftSourceLabel.isEmpty {
                Text(viewModel.draftSourceLabel)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
    }

    private func toneChip(_ tone: FollowUpAttempt.Tone) -> some View {
        let isSelected = viewModel.selectedTone == tone
        return Button {
            viewModel.selectedTone = tone
            Task { await viewModel.regenerate() }
        } label: {
            Text(tone.displayName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : Color.landitTextSecondary)
                .padding(.horizontal, LanditSpacing.md)
                .padding(.vertical, LanditSpacing.xs)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(isSelected ? Color.landitOrange : Color.landitCard)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(isSelected ? Color.clear : Color.landitBorder, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .disabled(viewModel.isGenerating)
    }

    private var recipientField: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text("To (optional)")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextSecondary)
            TextField("recruiter@\(viewModel.application.company.lowercased()).com", text: $viewModel.recipientEmail)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(LanditSpacing.sm)
                .background(Color.landitCard)
                .cornerRadius(LanditRadius.sm)
        }
    }

    private var subjectField: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text("Subject")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextSecondary)
            TextField("", text: $viewModel.subject)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .padding(LanditSpacing.sm)
                .background(Color.landitCard)
                .cornerRadius(LanditRadius.sm)
                .disabled(viewModel.isGenerating)
        }
    }

    private var bodyField: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            HStack {
                Text("Body")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
                Spacer()
                Text("\(viewModel.body.count) chars")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
            ZStack(alignment: .topLeading) {
                if viewModel.isGenerating && viewModel.body.isEmpty {
                    VStack {
                        ProgressView()
                            .controlSize(.small)
                        Text("Drafting…")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                }
                TextEditor(text: $viewModel.body)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(LanditSpacing.sm)
                    .frame(minHeight: 220)
                    .background(Color.landitCard)
                    .cornerRadius(LanditRadius.sm)
                    .disabled(viewModel.isGenerating)
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.landitYellow)
            Text(message)
                .font(.landitSmall)
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
        }
        .padding(LanditSpacing.sm)
        .background(Color.landitYellow.opacity(0.1))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(Color.landitYellow.opacity(0.4), lineWidth: 1)
        )
        .cornerRadius(LanditRadius.sm)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: LanditSpacing.md) {
            Button {
                Task { await viewModel.regenerate() }
            } label: {
                Label("Regenerate", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .foregroundStyle(Color.landitTextSecondary)
            .disabled(viewModel.isGenerating)

            Spacer()

            Button("Cancel") { dismiss() }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .foregroundStyle(Color.landitTextSecondary)

            Button {
                Task {
                    let opened = await viewModel.openInGmail()
                    if opened, let id = viewModel.pendingAttemptId {
                        onOpened(id)
                        dismiss()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "paperplane.fill")
                    Text("Open in Gmail")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, LanditSpacing.lg)
                .padding(.vertical, LanditSpacing.sm)
                .background(
                    LinearGradient(
                        colors: [Color.landitOrange, Color.landitRed],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .cornerRadius(LanditRadius.sm)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .disabled(viewModel.isGenerating || viewModel.body.isEmpty)
        }
        .padding(LanditSpacing.lg)
    }
}
