import AppKit
import SwiftUI

/// Onboarding card for on-device AI: detects Ollama / LM Studio and offers
/// a choice of installed chat models, or explains how to install one.
///
/// Reads `LocalAIProbe.shared` directly (never `@Environment`). Every state is
/// derived from the probe's observable state, never from registry snapshots.
struct LocalAISetupCard: View {
    @Bindable var vm: OnboardingViewModel
    private let probe = LocalAIProbe.shared
    @State private var copiedCommand: String?
    @State private var pending: LocalAIDetectionChoice?

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            header

            if let selection = vm.localAISelection {
                confirmedState(selection)
            } else if probe.state == .idle || probe.state == .probing {
                probingState
            } else if let choice = probe.suggestion(preferred: pending ?? AIProviderRouter.shared.localTextChoice) {
                detectedState(choice)
            } else if !probe.detections.isEmpty {
                runningWithoutModelsState
            } else {
                guidedSetupState
            }
        }
        .landitCard()
        .task { await LocalAIProbe.shared.probe() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: LanditSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.landitGreen.opacity(0.15))
                    .frame(width: 34, height: 34)
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.landitGreen)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Local AI on this Mac")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Text("Use an installed model for text features without an API key.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: States

    private var probingState: some View {
        HStack(spacing: LanditSpacing.sm) {
            ProgressView().controlSize(.small)
            Text("Checking for local AI on this Mac…")
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)
        }
    }

    private func detectedState(_ choice: LocalAIDetectionChoice) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack(spacing: LanditSpacing.md) {
                LocalModelPicker(selection: choice, pending: $pending)
                    .disabled(probe.isProbing)
                Button("Use for text AI") {
                    guard !probe.isProbing, probe.choices.contains(choice) else { return }
                    withAnimation(.spring(duration: 0.3)) { vm.localAISelection = choice }
                }
                .buttonStyle(LanditPrimaryButtonStyle(color: .routeAccent))
                .disabled(probe.isProbing)
                Spacer(minLength: 0)
                checkAgainButton
            }
            if let cloud = vm.contractAnalysisCloudProvider {
                note("With your current key, contract review will use \(cloud.displayName).")
            }
        }
    }

    private func confirmedState(_ selection: LocalAIDetectionChoice) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(Color.landitGreen)
                Text("Text model: \(selection.modelID) (\(selection.provider.displayName)).")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.landitTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Change model") {
                    withAnimation(.spring(duration: 0.3)) { vm.localAISelection = nil }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.landitBlue)
                .contentShape(Rectangle())
            }
            note("Live voice and video interviews require a Gemini key.")
            if let cloud = vm.contractAnalysisCloudProvider {
                note("Contract review stays on \(cloud.displayName).")
            } else {
                note("Contract review quality may be lower on a small local model.")
            }
        }
    }

    @ViewBuilder
    private var runningWithoutModelsState: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            if let ollama = probe.detection(for: .ollama) {
                if ollama.onlyCloudModels {
                    warning("Ollama only lists cloud models, which run on ollama.com. Pull a local model to keep data on this Mac.")
                } else {
                    warning("Ollama is running but has no chat models. Run:")
                }
                commandRow(LocalAIProbe.recommendedPullCommand)
            }
            if probe.detection(for: .lmStudio) != nil {
                warning("LM Studio is running but has no chat model loaded. Download a chat model (for example Llama 3.2 3B or Qwen3 4B) in LM Studio's Discover tab, then click Check again.")
            }
            HStack {
                Spacer(minLength: 0)
                checkAgainButton
            }
        }
    }

    private var guidedSetupState: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            Text("No local AI found. Set up Ollama in two steps:")
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)

            stepLabel(1, "Install Ollama")
            HStack(spacing: LanditSpacing.sm) {
                commandRow(LocalAIProbe.installCommand)
                Link(destination: LocalAIProbe.downloadURL) {
                    Text("or download")
                        .font(.system(size: 11))
                        .underline()
                        .foregroundStyle(Color.landitBlue)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
            }

            stepLabel(2, "Download the recommended model (Llama 3.2 3B, \(LocalAIProbe.recommendedModelSizeLabel))")
            commandRow(LocalAIProbe.recommendedPullCommand)

            HStack(alignment: .top, spacing: LanditSpacing.md) {
                Label(LocalAIProbe.ramNote, systemImage: "memorychip")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
                Spacer(minLength: 0)
                checkAgainButton
            }
        }
    }

    // MARK: Pieces

    private var checkAgainButton: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Button {
                Task { await LocalAIProbe.shared.probe(force: true) }
            } label: {
                HStack(spacing: LanditSpacing.xs) {
                    if probe.isProbing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    Text("Check again")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .disabled(probe.isProbing)

            if let lastProbed = probe.lastProbed, !probe.isProbing {
                Text("Last checked \(Text(lastProbed, style: .relative)) ago")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitTextTertiary)
                if probe.best == nil && probe.detections.isEmpty {
                    Text("If you just started Ollama, give it a few seconds and check again.")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.landitTextTertiary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 200, alignment: .trailing)
                }
            }
        }
    }

    private func commandRow(_ command: String) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Text(command)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Color.landitTextPrimary)
                .textSelection(.enabled)
            Spacer(minLength: LanditSpacing.sm)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copiedCommand = command
            } label: {
                Label(copiedCommand == command ? "Copied" : "Copy",
                      systemImage: copiedCommand == command ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.landitBlue)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, LanditSpacing.sm)
        .padding(.vertical, 6)
        .background(Color.landitInput)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(Color.landitBorder.opacity(0.3), lineWidth: 0.5)
        )
    }

    private func stepLabel(_ number: Int, _ text: String) -> some View {
        Text("\(number). \(text)")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.landitTextPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.landitTextTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.xs) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(Color.landitYellow)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
