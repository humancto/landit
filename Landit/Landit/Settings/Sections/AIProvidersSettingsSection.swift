import SwiftUI

// MARK: - API Key Guide Model

private struct APIKeyGuide {
    let providerName: String
    let url: URL
    let urlLabel: String
    let steps: [String]
    let tip: String

    static let gemini = APIKeyGuide(
        providerName: "Google Gemini",
        url: URL(string: "https://aistudio.google.com/apikey")!,
        urlLabel: "aistudio.google.com/apikey",
        steps: [
            "Click \"Create API Key\"",
            "Select your Google Cloud project (or create one)",
            "Copy the key and paste it here"
        ],
        tip: "Free tier: 60 requests/minute"
    )

    static let openai = APIKeyGuide(
        providerName: "OpenAI",
        url: URL(string: "https://platform.openai.com/api-keys")!,
        urlLabel: "platform.openai.com/api-keys",
        steps: [
            "Click \"Create new secret key\"",
            "Name it \"Landit\" and copy immediately — shown only once",
            "Requires billing setup (pay-as-you-go)"
        ],
        tip: "GPT-4o-mini recommended for cost efficiency"
    )

    static let anthropic = APIKeyGuide(
        providerName: "Anthropic",
        url: URL(string: "https://console.anthropic.com")!,
        urlLabel: "console.anthropic.com",
        steps: [
            "Go to Settings → API Keys → Create Key",
            "Copy and paste it here",
            "Requires credit purchase ($5 minimum)"
        ],
        tip: "Claude Sonnet recommended for career coaching"
    )

    static let groq = APIKeyGuide(
        providerName: "Groq",
        url: URL(string: "https://console.groq.com/keys")!,
        urlLabel: "console.groq.com/keys",
        steps: [
            "Click \"Create API Key\"",
            "Copy and paste it here"
        ],
        tip: "Free tier: generous rate limits — fastest inference speeds"
    )
}

// MARK: - API Key Guide Popover

private struct APIKeyGuidePopover: View {
    let guide: APIKeyGuide

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            // Header
            HStack(spacing: LanditSpacing.xs) {
                Image(systemName: "key.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.landitBlue)
                Text("Get your \(guide.providerName) key")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
            }

            // Clickable link
            Link(destination: guide.url) {
                HStack(spacing: LanditSpacing.xs) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10))
                    Text(guide.urlLabel)
                        .font(.landitCaption)
                        .underline()
                }
                .foregroundStyle(Color.landitBlue)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())

            // Steps
            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: LanditSpacing.sm) {
                        Text("\(index + 1).")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextTertiary)
                            .frame(width: 14, alignment: .trailing)
                        Text(step)
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Tip
            HStack(alignment: .top, spacing: LanditSpacing.xs) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.landitYellow)
                Text(guide.tip)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(LanditSpacing.sm)
            .background(Color.landitYellow.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
        }
        .padding(LanditSpacing.md)
        .frame(width: 260)
    }
}

// MARK: - AI Providers Section

/// Cloud provider API keys (Keychain-backed) and the model refresh control.
struct AIProvidersSettingsSection: View {
    @Bindable private var viewModel = SettingsViewModel.shared

    // Popover visibility — one per provider
    @State private var showGuide: [AIProvider: Bool] = [:]
    @State private var showKeyStorageDetails = false
    @State private var isRefreshingModels = false
    @State private var removalTarget: AIProvider?

    private func refreshAllModels() async {
        isRefreshingModels = true
        defer { isRefreshingModels = false }
        let keychain = KeychainService(
            operationPrompt: "Landit is retrieving your saved API keys to refresh the available models. The keys stay in your macOS Keychain."
        )
        for provider in AIProvider.cloudProviders where provider != .anthropic {
            if let key = try? keychain.getAPIKey(for: provider) {
                await ModelRegistryService.shared.fetchModels(for: provider, apiKey: key)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack(alignment: .center, spacing: LanditSpacing.md) {
                RobotAvatar(size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI Providers")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("Add a key only for the cloud services you want to use.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            HStack(alignment: .top, spacing: LanditSpacing.sm) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.landitPurple)
                Text("API keys are stored locally in your macOS Keychain. If macOS asks for your login keychain password, Landit is reading or saving a key you requested here—Landit never receives that password.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(LanditSpacing.md)
            .background(Color.landitPurple.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showKeyStorageDetails.toggle()
                }
            } label: {
                HStack(spacing: LanditSpacing.sm) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.landitPurple)
                    Text("Where are my keys stored?")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitTextPrimary)
                    Spacer()
                    Image(systemName: showKeyStorageDetails ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.landitTextTertiary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Where are my keys stored?")

            if showKeyStorageDetails {
                VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                    storageDetail("Storage", "macOS Keychain generic-password items")
                    storageDetail("New service", KeychainService.serviceIdentifier)
                    storageDetail("Older service", KeychainService.legacyServiceIdentifier)
                    storageDetail("Retrieved when", "You open cloud provider settings, save a provider key, refresh models, or use a cloud AI feature")
                    storageDetail("Not stored in", "Landit database, caches, recordings, or JSON/CSV exports")

                    Text("To inspect the entry yourself, open Keychain Access and search for either service name. Landit keeps keys masked and does not provide a raw-key export.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, LanditSpacing.xs)
                }
                .padding(LanditSpacing.md)
                .background(Color.landitCard.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                .overlay(
                    RoundedRectangle(cornerRadius: LanditRadius.sm)
                        .stroke(Color.landitBorder.opacity(0.5), lineWidth: 0.5)
                )
            }

            Text("API Keys")
                .font(.landitSmall)
                .foregroundStyle(Color.landitTextTertiary)
                .textCase(.uppercase)
                .padding(.top, LanditSpacing.xs)

            ForEach(AIProvider.cloudProviders, id: \.self) { provider in
                HStack(spacing: LanditSpacing.md) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(SettingsProviderPalette.color(for: provider).opacity(0.15))
                            .frame(width: 28, height: 28)
                        AIProviderLogoView(provider, size: 16)
                    }
                    Circle()
                        .fill(
                            !viewModel.keychainStatusLoaded
                                || viewModel.keyStatuses[provider] == nil
                                ? Color.landitTextTertiary.opacity(0.6)
                                : viewModel.keyStatuses[provider] == true
                                    ? Color.landitGreen
                                    : Color.landitRed.opacity(0.6)
                        )
                        .frame(width: 6, height: 6)
                    HStack(spacing: LanditSpacing.xs) {
                        Text(provider.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.landitTextPrimary)
                        Button {
                            showGuide[provider] = !(showGuide[provider] ?? false)
                        } label: {
                            Image(systemName: "questionmark.circle")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.landitTextTertiary)
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .popover(
                            isPresented: Binding(
                                get: { showGuide[provider] ?? false },
                                set: { showGuide[provider] = $0 }
                            ),
                            arrowEdge: .bottom
                        ) {
                            APIKeyGuidePopover(guide: apiKeyGuide(for: provider))
                        }
                    }
                    .frame(width: 120, alignment: .leading)
                    let saved = viewModel.keyStatuses[provider] == true
                    let draft = (viewModel.apiKeys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    SecureField(saved ? "Saved in Keychain" : "API key", text: Binding(
                        get: { viewModel.apiKeys[provider] ?? "" },
                        set: { viewModel.apiKeys[provider] = $0 }
                    ))
                    .privacySensitive()
                    .textFieldStyle(.plain)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextPrimary)
                    .padding(LanditSpacing.sm)
                    .background(Color.landitInput)
                    .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                    if saved && draft.isEmpty {
                        Button("Remove", role: .destructive) {
                            removalTarget = provider
                        }
                        .accessibilityLabel("Remove saved \(provider.displayName) key")
                    } else {
                        Button(saved ? "Replace" : "Save") {
                            viewModel.saveKey(for: provider)
                        }
                        .buttonStyle(LanditPrimaryButtonStyle())
                        .disabled(draft.isEmpty)
                    }
                }
            }

            // Refresh models section
            if viewModel.keyStatuses.values.contains(true) {
                Divider().background(Color.landitBorder)

                VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                    HStack(spacing: LanditSpacing.sm) {
                        Image(systemName: "sparkle.magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.landitPurple)
                        Text("Available Models")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.landitTextPrimary)
                        Spacer()
                        Button {
                            Task { await refreshAllModels() }
                        } label: {
                            HStack(spacing: LanditSpacing.xs) {
                                if isRefreshingModels {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                Text("Refresh Models")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .buttonStyle(LanditSecondaryButtonStyle())
                        .disabled(isRefreshingModels)
                    }

                    Text("Fetches the latest models from your configured providers. Model pickers across the app will update automatically.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextTertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    // Show last-fetched timestamps
                    let registry = ModelRegistryService.shared
                    let fetched = AIProvider.allCases.filter { registry.lastFetched[$0] != nil }
                    if !fetched.isEmpty {
                        HStack(spacing: LanditSpacing.lg) {
                            ForEach(fetched, id: \.self) { provider in
                                if let date = registry.lastFetched[provider] {
                                    HStack(spacing: 4) {
                                        AIProviderLogoView(provider, size: 12)
                                        Text("\(registry.fetchedModels[provider]?.count ?? 0) models")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(Color.landitTextSecondary)
                                        Text("· \(date.formatted(.relative(presentation: .named)))")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Color.landitTextTertiary)
                                    }
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
        .landitCard()
        .onDisappear { viewModel.apiKeys.removeAll() }
        .alert("Remove saved key?", isPresented: Binding(
            get: { removalTarget != nil },
            set: { if !$0 { removalTarget = nil } }
        ), presenting: removalTarget) { provider in
            Button("Remove", role: .destructive) { viewModel.removeKey(for: provider) }
            Button("Cancel", role: .cancel) {}
        } message: { provider in
            Text("Landit will remove the \(provider.displayName) key from this Mac. You can add it again later.")
        }
    }

    private func storageDetail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.sm) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.landitTextSecondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .foregroundStyle(Color.landitTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - API Key Guide Helper

    private func apiKeyGuide(for provider: AIProvider) -> APIKeyGuide {
        switch provider {
        case .gemini:    return .gemini
        case .openai:    return .openai
        case .anthropic: return .anthropic
        case .groq:      return .groq
        case .ollama, .lmStudio:
            preconditionFailure("Local providers have no API key guide")
        }
    }
}
