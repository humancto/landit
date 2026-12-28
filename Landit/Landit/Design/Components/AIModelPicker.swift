import SwiftUI

/// Compact inline picker: flat dropdown of all models from configured providers.
/// No tier/provider grouping — just a simple list of models the user can pick from.
/// Disabled models (e.g., non-Gemini for Live interviews) show a tooltip.
struct AIModelPicker: View {
    let feature: AIFeature

    private var router: AIProviderRouter { AIProviderRouter.shared }

    private var resolved: (provider: AIProvider, model: AIModel) {
        router.resolve(feature: feature)
    }

    private struct ModelOption: Identifiable {
        let provider: AIProvider
        let model: AIModel
        var id: String { provider.rawValue + "/" + model.id }
    }

    private var allModels: [ModelOption] {
        router.configuredProviders().flatMap { provider in
            provider.models
                .filter { $0.tier != .live } // Live models are locked, never shown in picker
                .map { ModelOption(provider: provider, model: $0) }
        }
    }

    private func brandColor(for provider: AIProvider) -> Color {
        switch provider {
        case .gemini:    return Color(hex: "8E75B2")
        case .openai:    return Color(hex: "10A37F")
        case .anthropic: return Color(hex: "D4A27F")
        case .groq:      return Color(hex: "F04D22")
        case .ollama:    return Color(hex: "7C3AED")
        case .lmStudio:  return Color(hex: "06B6D4")
        }
    }

    var body: some View {
        if allModels.isEmpty {
            setupLabel
        } else if allModels.count == 1, let only = allModels.first {
            staticLabel(only.provider, only.model)
        } else {
            Menu {
                ForEach(allModels) { entry in
                    Button {
                        router.setModel(entry.model, for: feature, provider: entry.provider)
                    } label: {
                        HStack {
                            Text(entry.provider.isLocal
                                 ? "\(entry.model.name) · \(entry.provider.displayName)"
                                 : entry.model.name)
                            Spacer()
                            Text(entry.model.costHint)
                                .foregroundStyle(.secondary)
                            if entry.provider == resolved.provider && entry.model.id == resolved.model.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }

                Divider()

                Button {
                    router.setProvider(nil, for: feature)
                } label: {
                    Label("Use Default", systemImage: "arrow.uturn.backward")
                }
                .disabled(router.featureProvider[feature] == nil)
            } label: {
                chip(resolved.provider, resolved.model)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    // MARK: - Subviews

    private var setupLabel: some View {
        Label("Set up a model in Settings → AI", systemImage: "slider.horizontal.3")
            .font(.callout).foregroundStyle(Color.landitTextSecondary)
            .help("Use a local model without an API key, or configure a cloud provider.")
    }

    private func staticLabel(_ provider: AIProvider, _ model: AIModel) -> some View {
        HStack(spacing: 5) {
            AIProviderLogoView(provider, size: 14)
            Text(model.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.landitTextSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(brandColor(for: provider).opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func chip(_ provider: AIProvider, _ model: AIModel) -> some View {
        HStack(spacing: 5) {
            AIProviderLogoView(provider, size: 14)
            Text(model.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.landitTextSecondary)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(Color.landitTextTertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(brandColor(for: provider).opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
}
