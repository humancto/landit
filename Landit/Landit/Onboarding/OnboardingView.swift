import SwiftUI

// MARK: - Root Onboarding View

struct OnboardingView: View {
    @Binding var isComplete: Bool
    @State private var vm = OnboardingViewModel()

    // Shared transition state
    @State private var appeared = false
    @State private var pendingFinish: FinishIntent?

    var body: some View {
        ZStack {
            // Full-bleed background
            Color.landitBg.ignoresSafeArea()

            // Subtle radial glow that shifts per step
            RadialGradient(
                colors: [stepAccent.opacity(0.07), Color.clear],
                center: .center,
                startRadius: 0,
                endRadius: 600
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.7), value: vm.step)

            VStack(spacing: 0) {
                // Progress bar strip
                progressBar

                Spacer(minLength: 0)

                // Step content
                Group {
                    switch vm.step {
                    case .welcome:       WelcomeStepView()
                    case .profile:       ProfileStepView(vm: vm)
                    case .aiSetup:
                        // Centered like the other steps when it fits; scrolls
                        // only when the window is too short for the local AI card.
                        ViewThatFits(in: .vertical) {
                            AISetupStepView(vm: vm)
                            ScrollView(.vertical) {
                                AISetupStepView(vm: vm)
                                    .padding(.vertical, LanditSpacing.md)
                            }
                        }
                    case .notifications: NotificationsStepView(vm: vm)
                    case .firstInterview: FirstInterviewStepHost(vm: vm)
                    }
                }
                .frame(maxWidth: 560)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    )
                )

                Spacer(minLength: 0)

                // Navigation footer
                navigationFooter
            }
        }
        .frame(minWidth: 720, minHeight: 540)
        .onAppear {
            withAnimation(.easeOut(duration: 0.5)) { appeared = true }
        }
        // `presenting:` hands the intent to the action as a value, so it
        // survives SwiftUI clearing `pendingFinish` before the action runs.
        .alert(
            "How Landit stores API keys",
            isPresented: Binding(
                get: { pendingFinish != nil },
                set: { if !$0 { pendingFinish = nil } }
            ),
            presenting: pendingFinish
        ) { intent in
            Button("Continue") {
                Task { await finishOnboarding(intent) }
            }
            Button("Not Now", role: .cancel) { }
        } message: { _ in
            Text("Landit stores the API keys you selected in your macOS Keychain. macOS may ask for your login keychain password to approve this one-time access. Landit never receives that password, and the keys remain on this Mac.")
        }
    }

    // MARK: Progress Bar

    private var progressBar: some View {
        HStack(spacing: LanditSpacing.xs) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { s in
                Capsule()
                    .fill(
                        s.rawValue <= vm.step.rawValue
                            ? stepAccent
                            : Color.landitBorder.opacity(0.4)
                    )
                    .frame(height: 3)
                    .animation(.spring(duration: 0.4), value: vm.step)
            }
        }
        .padding(.horizontal, LanditSpacing.xxl + LanditSpacing.xl)
        .padding(.top, LanditSpacing.xl)
        .padding(.bottom, LanditSpacing.sm)
    }

    // MARK: Navigation Footer

    private var navigationFooter: some View {
        HStack(spacing: LanditSpacing.lg) {
            // Back button
            if vm.step != .welcome {
                Button {
                    withAnimation(.spring(duration: 0.35)) { vm.goBack() }
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Back")
                    }
                    .foregroundStyle(Color.landitTextSecondary)
                    .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .disabled(vm.isSaving)
            }

            Spacer()

            // Skip (AI step only — keys are optional)
            if vm.step == .aiSetup && !vm.hasAnyAI {
                Button("Skip for now") {
                    withAnimation(.spring(duration: 0.35)) { vm.advance() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Color.landitTextTertiary)
                .contentShape(Rectangle())
            }

            // Skip the warm-up interview (every phase except a finished score)
            if vm.step == .firstInterview && vm.firstInterview?.phase != .scored {
                Button("Skip for now") { requestFinish(.skip) }
                    .buttonStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitTextTertiary)
                    .contentShape(Rectangle())
                    .disabled(vm.isSaving)
            }

            // Primary CTA
            primaryButton
        }
        .padding(.horizontal, LanditSpacing.xxl + LanditSpacing.xl)
        .padding(.bottom, LanditSpacing.xxl)
        .padding(.top, LanditSpacing.lg)
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch vm.step {
        case .welcome:
            Button("Get Started") {
                withAnimation(.spring(duration: 0.35)) { vm.advance() }
            }
            .buttonStyle(LanditPrimaryButtonStyle())

        case .profile:
            Button("Continue") {
                guard vm.profileIsValid else {
                    ToastManager.shared.show("Please enter your first name to continue.", style: .error)
                    return
                }
                withAnimation(.spring(duration: 0.35)) { vm.advance() }
            }
            .buttonStyle(LanditPrimaryButtonStyle())

        case .aiSetup:
            Button(vm.hasAtLeastOneKey ? "Continue" : "Continue") {
                withAnimation(.spring(duration: 0.35)) { vm.advance() }
            }
            .buttonStyle(LanditPrimaryButtonStyle())

        case .notifications:
            Button("Continue") {
                withAnimation(.spring(duration: 0.35)) { vm.advance() }
            }
            .buttonStyle(LanditPrimaryButtonStyle())

        case .firstInterview:
            switch vm.firstInterview?.phase {
            case .scored:
                finishButton("Finish & open Landit", intent: .finish)
            case .unavailable, .failed:
                finishButton("Start Using Landit", intent: .skip)
            default:
                // Start / Submit live inside the step.
                EmptyView()
            }
        }
    }

    private func finishButton(_ title: String, intent: FinishIntent) -> some View {
        Button {
            requestFinish(intent)
        } label: {
            if vm.isSaving {
                HStack(spacing: LanditSpacing.sm) {
                    ProgressView().controlSize(.small)
                    Text("Setting up...")
                }
            } else {
                Text(title)
            }
        }
        .buttonStyle(LanditPrimaryButtonStyle())
        .disabled(vm.isSaving)
    }

    /// Shows the Keychain explanation first when keys will be saved. "Not
    /// Now" leaves the interview untouched.
    private func requestFinish(_ intent: FinishIntent) {
        guard !vm.isSaving else { return }
        if vm.hasAtLeastOneKey {
            pendingFinish = intent
        } else {
            Task { await finishOnboarding(intent) }
        }
    }

    private func finishOnboarding(_ intent: FinishIntent) async {
        guard await vm.commitFinish(intent) else { return }
        isComplete = true
        BackgroundScheduler.shared.startAll()
    }

    // MARK: Step accent colour (drives glow + progress bar)

    private var stepAccent: Color {
        switch vm.step {
        case .welcome:       return .landitBlue
        case .profile:       return .landitGreen
        case .aiSetup:       return .landitPurple
        case .notifications: return .landitOrange
        case .firstInterview: return .landitGreen
        }
    }
}
