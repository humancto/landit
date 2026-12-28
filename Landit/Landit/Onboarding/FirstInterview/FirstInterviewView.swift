import SwiftUI

/// Last onboarding step: "Try a 3-question interview" (KIN-19).
///
/// Always a ScrollView so view identity stays stable across phases. The
/// footer's Skip / Finish buttons live in `OnboardingView`.
struct FirstInterviewView: View {
    @Bindable var vm: FirstInterviewViewModel
    @Bindable var onboarding: OnboardingViewModel

    @FocusState private var editorFocused: Bool

    private static let bottomID = "first-interview-bottom"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                    OnboardingChrome.stepHeader(
                        mascot: AnyView(MoonAstronautMascot(size: 72, accent: .landitGreen)),
                        title: "Try a 3-question interview",
                        subtitle: "Text only, about a minute. You'll get a score right away."
                    )

                    phaseContent

                    OnboardingSampleDataToggle(vm: onboarding)

                    Color.clear.frame(height: 1).id(Self.bottomID)
                }
                .padding(.horizontal, LanditSpacing.xxl)
                .padding(.vertical, LanditSpacing.md)
            }
            .onChange(of: vm.phase) { _, phase in
                if case .asking = phase { editorFocused = true }
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo(scrollTarget(for: phase), anchor: .center)
                }
            }
        }
    }

    private func scrollTarget(for phase: FirstInterviewViewModel.Phase) -> String {
        switch phase {
        case .asking(let i), .thinking(let i): return "question-\(i)"
        default: return Self.bottomID
        }
    }

    // MARK: Phases

    @ViewBuilder
    private var phaseContent: some View {
        switch vm.phase {
        case .intro:
            introCard
        case .resolving:
            statusRow("Checking your AI setup…")
                .landitCard()
        case .unavailable(let reason):
            unavailableCard(reason)
        case .asking, .thinking:
            questionSection
        case .scoring:
            scoringCard
        case .scored:
            scoredCard
        case .failed(let message):
            failedCard(message)
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text(vm.role.isEmpty ? "General practice" : "Practicing for: \(vm.role)")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.landitTextPrimary)
            Text("Three behavioral questions, answered in writing. Landit scores your answers with the AI you just set up.")
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Start interview") { vm.start() }
                .buttonStyle(LanditPrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }

    private func unavailableCard(_ reason: FirstInterviewViewModel.UnavailableReason) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text(Self.unavailableMessage(reason))
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Check again") { vm.start() }
                .buttonStyle(LanditSecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }

    static func unavailableMessage(_ reason: FirstInterviewViewModel.UnavailableReason) -> String {
        switch reason {
        case .noProvider:
            return "No AI provider is ready. Go back to add a key or start Ollama, or skip for now. Already saved a key in an earlier version? Open it once in Settings › AI after setup and it will work here next time."
        case .keyRejected(let name):
            return FirstInterviewViewModel.keyRejectedMessage(name)
        }
    }

    // MARK: Questions

    private var questionSection: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            ForEach(Array(vm.questions.enumerated()), id: \.offset) { index, question in
                questionCard(index: index, question: question)
                    .id("question-\(index)")
            }
            answerEditor
        }
    }

    private func questionCard(index: Int, question: String) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text("Question \(index + 1) of \(FirstInterviewViewModel.questionCount)")
                .font(.landitLabel)
                .foregroundStyle(Color.landitGreen)
            Text(question)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.landitTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if vm.answers.indices.contains(index) {
                Text(vm.answers[index])
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextSecondary)
                    .lineLimit(3)
                    .padding(.top, LanditSpacing.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard(padding: LanditSpacing.md)
    }

    private var isThinking: Bool {
        if case .thinking = vm.phase { return true }
        return false
    }

    private var answerEditor: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $vm.inputText)
                    .font(.landitBody)
                    .scrollContentBackground(.hidden)
                    .focused($editorFocused)
                    .disabled(isThinking)
                    .accessibilityLabel("Your answer")
                if vm.inputText.isEmpty {
                    Text("Your answer")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextTertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 72, maxHeight: 180)
            .padding(LanditSpacing.sm)
            .background(Color.landitInput)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(Color.landitBorder.opacity(0.3), lineWidth: 0.5)
            )

            HStack(spacing: LanditSpacing.sm) {
                if vm.answerWasTrimmed {
                    Text("Answers are limited to 2,000 characters.")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitYellow)
                } else {
                    Text("⌘↩ to submit")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                if vm.inputText.count > 1500 {
                    Text("\(vm.inputText.count.formatted()) / \(FirstInterviewViewModel.maxAnswerLength.formatted())")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()
                if isThinking {
                    ProgressView().controlSize(.small)
                    Text("Thinking…")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                Button("Submit") { vm.submit() }
                    .buttonStyle(LanditPrimaryButtonStyle())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!vm.canSubmit)
            }
        }
    }

    // MARK: Scoring / result

    private var scoringCard: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                statusRow(vm.scoringElapsedText(now: context.date))
                if let hint = vm.scoringSlowHint(now: context.date) {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .landitCard()
    }

    @ViewBuilder
    private var scoredCard: some View {
        if let session = vm.scoredSession {
            VStack(alignment: .leading, spacing: LanditSpacing.md) {
                HStack(spacing: LanditSpacing.md) {
                    ScoreBadge(score: session.overallScore)
                    Text("Your warm-up score")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                }
                if !session.summary.isEmpty && ScorecardCardModel.isShareable(session) {
                    Text(session.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if ScorecardCardModel.isShareable(session) {
                    ScorecardShareButtons(session: session)
                    Text("Saved to Session History when you finish setup.")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                } else {
                    Text("Detailed feedback wasn't available this time, so this one won't be saved.")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .landitCard()
        }
    }

    private func failedCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Retry") { vm.retry() }
                .buttonStyle(LanditSecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }

    private func statusRow(_ text: String) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Color.landitTextSecondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
private struct FirstInterviewPreview: View {
    let phase: FirstInterviewViewModel.Phase
    var shareable = true

    var body: some View {
        FirstInterviewView(vm: .preview(phase, shareable: shareable), onboarding: OnboardingViewModel())
            .frame(width: 720, height: 540)
            .background(Color.landitBg)
            .preferredColorScheme(.dark)
    }
}

#Preview("Intro") { FirstInterviewPreview(phase: .intro) }
#Preview("Resolving") { FirstInterviewPreview(phase: .resolving) }
#Preview("No provider") { FirstInterviewPreview(phase: .unavailable(.noProvider)) }
#Preview("Key rejected") { FirstInterviewPreview(phase: .unavailable(.keyRejected(providerName: "Groq"))) }
#Preview("Asking 2") { FirstInterviewPreview(phase: .asking(1)) }
#Preview("Thinking 2") { FirstInterviewPreview(phase: .thinking(1)) }
#Preview("Scoring") { FirstInterviewPreview(phase: .scoring) }
#Preview("Scored") { FirstInterviewPreview(phase: .scored) }
#Preview("Scored fallback") { FirstInterviewPreview(phase: .scored, shareable: false) }
#Preview("Failed") { FirstInterviewPreview(phase: .failed(FirstInterviewViewModel.scoringFailedMessage)) }
#endif
