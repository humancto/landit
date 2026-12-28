import SwiftUI

extension CoverLetterView {
    // MARK: - Output panel (right column)

    var outputPanel: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                panelHeader(
                    viewModel.mode == .generate ? "Generated Letter" : "Your Draft",
                    icon: viewModel.mode == .generate ? "doc.text.fill" : "pencil.and.outline",
                    tint: .landitPurple
                )
                Spacer()
                if viewModel.mode == .generate && !viewModel.generatedText.isEmpty {
                    HStack(spacing: 6) {
                        outputActionButton(icon: "doc.on.doc", label: "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(viewModel.generatedText, forType: .string)
                        }
                        outputActionButton(icon: "chart.bar.fill", label: viewModel.isScoring ? "Scoring…" : "Score") {
                            Task { await viewModel.scoreCoverLetter() }
                        }
                        .disabled(viewModel.isScoring)
                        outputActionButton(icon: "square.and.arrow.down", label: "Save") {
                            Task { await viewModel.saveToDocuments() }
                        }
                    }
                }
            }

            if viewModel.mode == .generate {
                if viewModel.generatedText.isEmpty {
                    generateEmptyState
                } else {
                    outputEditor($viewModel.generatedText)
                }
            } else {
                outputEditor($viewModel.existingText, placeholder: "Paste your draft cover letter here, then hit Score on the left…")
            }
        }
        .padding(LanditSpacing.lg)
        .background(Color.landitCard)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(Color.landitBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }

    private func outputActionButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Color.landitBlue)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.landitBlue.opacity(0.12))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.landitBlue.opacity(0.3), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var generateEmptyState: some View {
        VStack(spacing: LanditSpacing.md) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.landitBlue.opacity(0.6), Color.landitPurple.opacity(0.6)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .symbolEffect(.pulse, options: .repeating.speed(0.4))
            VStack(spacing: 4) {
                Text("Your letter will appear here")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Text("Pick a job, click Generate, and watch the sloth work its magic.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 360)
        .background(
            LinearGradient(
                colors: [Color.landitBlue.opacity(0.04), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(Color.landitBorder.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
    }

    private func outputEditor(_ text: Binding<String>, placeholder: String? = nil) -> some View {
        ZStack(alignment: .topLeading) {
            if let placeholder, text.wrappedValue.isEmpty {
                Text(placeholder)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextTertiary.opacity(0.7))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
            }
            TextEditor(text: text)
                .font(.system(size: 13))
                .lineSpacing(4)
                .foregroundStyle(Color.landitTextPrimary)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(minHeight: 360)
        }
        .background(Color.landitInput)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(Color.landitBorder, lineWidth: 1)
        )
    }
}
