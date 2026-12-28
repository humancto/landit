import SwiftUI

// MARK: - Step 3: AI Setup

struct AISetupStepView: View {
    @Bindable var vm: OnboardingViewModel
    @State private var appeared = false
    @State private var showCloudProviders = false

    private var validation: [AIProvider: KeyValidation] {
        get { vm.keyValidation }
        nonmutating set { vm.keyValidation = newValue }
    }

    private let providers: [(AIProvider, String, Color, String)] = [
        (.gemini,    "Google Gemini",  .landitBlue,   "Free tier available. Recommended for new users. Powers Live Interviews."),
        (.openai,    "OpenAI",         .landitGreen,  "GPT-4o and o-series models. Great for resume and cover letter generation."),
        (.anthropic, "Anthropic",      Color(red: 0.85, green: 0.45, blue: 0.3), "Claude models. Exceptional reasoning for interview coaching."),
        (.groq,      "Groq",           .landitPurple, "Lightning-fast inference. Best for real-time scoring and quick analysis."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xl) {
            OnboardingChrome.stepHeader(
                mascot: AnyView(DragonMascot(size: 72, accent: .landitPurple)),
                title: "Connect your AI",
                subtitle: "Run a free model on this Mac, or bring your own key. Keys are stored securely in macOS Keychain."
            )

            LocalAISetupCard(vm: vm)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 10)
                .animation(.easeOut(duration: 0.45).delay(0.1), value: appeared)

            VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                if vm.localAISelection != nil || LocalAIProbe.shared.best != nil {
                    DisclosureGroup(isExpanded: $showCloudProviders) {
                        cloudProviderRows
                            .padding(.top, LanditSpacing.sm)
                    } label: {
                        Text("Cloud providers & API keys")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                } else {
                    cloudProviderRows
                }
            }
            .landitCard()
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 10)
            .animation(.easeOut(duration: 0.45).delay(0.15), value: appeared)

            aiFeatureGrid
                .opacity(appeared ? 1 : 0)
                .animation(.easeOut(duration: 0.45).delay(0.3), value: appeared)
        }
        .padding(.horizontal, LanditSpacing.xxl)
        .onAppear { appeared = true }
    }

    private var cloudProviderRows: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            Text("Cloud usage is billed by your provider. Live voice and video require a Gemini key.")
                .font(.system(size: 11))
                .foregroundStyle(Color.landitTextTertiary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(providers, id: \.0.rawValue) { (provider, name, color, hint) in
                providerRow(provider: provider, name: name, color: color, hint: hint)
            }
        }
    }

    private func providerRow(provider: AIProvider, name: String, color: Color, hint: String) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack(spacing: LanditSpacing.md) {
                // Logo badge
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(color.opacity(0.15))
                        .frame(width: 34, height: 34)
                    AIProviderLogoView(provider, size: 18)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text(hint)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                // Validation status indicator
                validationIndicator(for: provider)
            }

            // Key field
            HStack(spacing: LanditSpacing.sm) {
                SecureField("API key", text: Binding(
                    get: { vm.apiKeys[provider] ?? "" },
                    set: { vm.apiKeys[provider] = $0 }
                ))
                .privacySensitive()
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Color.landitTextPrimary)
                .padding(LanditSpacing.sm)
                .background(Color.landitInput)
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                .overlay(
                    RoundedRectangle(cornerRadius: LanditRadius.sm)
                        .stroke(Color.landitBorder.opacity(0.3), lineWidth: 0.5)
                )

                // Test button
                let currentKey = vm.draftKey(for: provider)
                if !currentKey.isEmpty && validation[provider] != .testing {
                    Button {
                        testKey(provider: provider, key: currentKey)
                    } label: {
                        Text("Test")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.landitBlue)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }
            .onChange(of: vm.apiKeys[provider]) { _, _ in
                validation[provider] = .idle
            }
        }
        .padding(LanditSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .fill(Color.landitInput.opacity(0.4))
        )
    }

    private var aiFeatureGrid: some View {
        HStack(spacing: LanditSpacing.md) {
            let textNote = vm.localAISelection != nil ? "On-device" : "Local model or any key"
            aiFeaturePill(icon: "sparkles",          label: "Job Scoring",      note: textNote)
            aiFeaturePill(icon: "mic.badge.plus",    label: "Live Interviews",  note: "Gemini only")
            aiFeaturePill(icon: "doc.text.magnifyingglass", label: "Resume Analysis", note: textNote)
        }
    }

    @ViewBuilder
    private func validationIndicator(for provider: AIProvider) -> some View {
        let key = vm.draftKey(for: provider)
        switch validation[provider] ?? .idle {
        case .idle:
            Circle()
                .fill(key.isEmpty ? Color.landitBorder.opacity(0.5) : Color.landitYellow)
                .frame(width: 7, height: 7)
        case .testing:
            ProgressView()
                .controlSize(.small)
                .frame(width: 14, height: 14)
        case .valid:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.landitGreen)
        case .invalid(let message):
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.landitRed)
                .help(message)
        }
    }

    private func testKey(provider: AIProvider, key: String) {
        // Prefix validation
        let prefix = provider.keyPrefix
        if !prefix.isEmpty && !key.hasPrefix(prefix) {
            validation[provider] = .invalid("Check the key format for this provider")
            return
        }

        validation[provider] = .testing
        Task {
            do {
                guard let client = OnboardingViewModel.makeCloudClient(provider: provider, apiKey: key) else {
                    validation[provider] = .invalid("Local providers don't use API keys")
                    return
                }
                let modelID = provider.defaultModel(for: .fast)?.id
                _ = try await client.complete(prompt: "Say ok", systemPrompt: nil, model: modelID, timeout: 10)
                vm.finishKeyTest(.valid, for: provider, testedKey: key)
            } catch {
                let message = error.localizedDescription
                let reason: String
                if message.contains("401") || message.contains("403") || message.lowercased().contains("invalid") || message.lowercased().contains("unauthorized") {
                    reason = "Invalid API key"
                } else if message.lowercased().contains("rate") {
                    reason = "Rate limited — try again later"
                } else if message.lowercased().contains("timeout") || message.lowercased().contains("timed out") {
                    reason = "Request timed out"
                } else {
                    reason = "Couldn’t check this key. Please try again."
                }
                vm.finishKeyTest(.invalid(reason), for: provider, testedKey: key)
            }
        }
    }

    private func aiFeaturePill(icon: String, label: String, note: String) -> some View {
        VStack(spacing: LanditSpacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Color.landitPurple)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.landitTextPrimary)
            Text(note)
                .font(.system(size: 10))
                .foregroundStyle(Color.landitTextTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(LanditSpacing.md)
        .background(Color.landitPurple.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(Color.landitPurple.opacity(0.15), lineWidth: 0.5)
        )
    }
}
