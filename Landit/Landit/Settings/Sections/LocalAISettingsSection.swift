import SwiftUI

/// A model menu shared by setup and Settings. The provider disambiguates
/// identical model tags offered by two different local servers.
struct LocalModelPicker: View {
    let selection: LocalAIDetectionChoice
    @Binding var pending: LocalAIDetectionChoice?

    var body: some View {
        Picker("Local text model", selection: Binding(get: { selection }, set: { pending = $0 })) {
            ForEach(LocalAIProbe.shared.choices, id: \.self) { choice in
                Text("\(choice.modelID) · \(choice.provider.displayName)").tag(choice)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(.large)
        .help("\(selection.modelID) · \(selection.provider.displayName)")
    }
}

struct LocalAISettingsSection: View {
    private let probe = LocalAIProbe.shared
    private let router = AIProviderRouter.shared
    @State private var pending: LocalAIDetectionChoice?
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.lg) {
            HStack(spacing: LanditSpacing.md) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.routeAccent)
                    .frame(width: 40, height: 40)
                    .background(Color.routeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Local AI").font(.landitSectionHeader)
                    Text("Use a model on this Mac for job scoring, writing and interview practice. No API key needed.")
                        .font(.callout).foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    Task { await probe.probe(force: true) }
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(LanditSecondaryButtonStyle(color: .routeAccent))
                .disabled(probe.isProbing)
            }

            if probe.state == .idle || probe.state == .probing {
                ProgressView("Checking this Mac…").controlSize(.small)
            } else {
                if let choice = probe.suggestion(preferred: pending ?? router.localTextChoice) {
                    modelSelection(choice)
                        .disabled(probe.isProbing)
                }

                if let saved = router.localTextChoice, !probe.choices.contains(saved) {
                    Label("Saved model \(saved.modelID) is unavailable. Check \(saved.provider.displayName) or choose another model.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(Color.landitOrange)
                }

                VStack(spacing: LanditSpacing.md) {
                    server(.ollama, download: LocalAIProbe.downloadURL)
                    Divider()
                    server(.lmStudio, download: URL(string: "https://lmstudio.ai")!)
                }

                HStack {
                    if probe.isProbing {
                        ProgressView().controlSize(.small)
                        Text("Checking this Mac…")
                    } else if let date = probe.lastProbed {
                        Text("Checked \(date, style: .time)")
                    }
                    Spacer()
                    if router.hasAnyLocalRouting {
                        Button("Restore automatic selection") { confirmReset = true }
                            .buttonStyle(.link)
                    }
                }
                .font(.callout).foregroundStyle(Color.landitTextSecondary)
            }
        }
        .landitCard()
        .task { await probe.probe() }
        .confirmationDialog("Restore automatic selection?", isPresented: $confirmReset) {
            Button("Restore automatic selection", role: .destructive) {
                router.clearLocalRouting()
                pending = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Landit will clear local model choices. Automatic selection can use a cloud provider with a saved key.")
        }
    }

    private func modelSelection(_ choice: LocalAIDetectionChoice) -> some View {
        let saved = router.localTextChoice
        return VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack(spacing: LanditSpacing.md) {
                Text("Text model").font(.headline).fixedSize()
                LocalModelPicker(selection: choice, pending: $pending)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if saved == choice {
                    Label("Selected for text AI", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.medium)).foregroundStyle(Color.landitGreen)
                        .fixedSize()
                } else {
                    Button("Use for text AI") {
                        if probe.selectForText(choice, router: router) { pending = nil }
                    }
                    .buttonStyle(LanditPrimaryButtonStyle(color: .routeAccent))
                    .fixedSize()
                }
            }
            if saved != choice {
                Text("This will set the model for all text features, including contract review. You can change individual features later.")
                    .font(.callout).foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(LanditSpacing.md)
        .background(Color.routeAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: LanditRadius.md))
    }

    private func server(_ provider: AIProvider, download: URL) -> some View {
        let detection = probe.detection(for: provider)
        return VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: provider.symbolName)
                    .foregroundStyle(Color.landitTextSecondary).frame(width: 24)
                Text(provider.displayName).font(.body.weight(.medium))
                Spacer()
                if let detection {
                    let count = detection.models.count
                    Label(count == 1 ? "1 model available" : "\(count) models available", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(count == 0 ? Color.landitTextSecondary : Color.landitGreen)
                } else {
                    Text("Not detected").foregroundStyle(Color.landitTextSecondary)
                    Link(destination: download) { Label("Get \(provider.displayName)", systemImage: "arrow.up.right") }
                }
            }
            .font(.callout)
            if let detection, detection.models.isEmpty {
                Text(provider == .ollama
                     ? "Download a chat model with \(LocalAIProbe.recommendedPullCommand), then check again."
                     : "Load a chat model in LM Studio, start its local server and check again.")
                    .textSelection(.enabled).foregroundStyle(Color.landitTextSecondary)
                if detection.onlyCloudModels {
                    Text("Cloud models are excluded from local AI.").foregroundStyle(Color.landitTextSecondary)
                }
            }
        }
    }
}
