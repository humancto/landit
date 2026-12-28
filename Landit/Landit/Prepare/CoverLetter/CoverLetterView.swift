import SwiftUI

struct CoverLetterView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel = CoverLetterViewModel.shared
    var isSheet: Bool = false
    private var appState: AppState { AppState.shared }

    var body: some View {
        VStack(spacing: 0) {
            heroHeader

            Divider().background(Color.landitBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                    // Resume preflight banner
                    if viewModel.resumeMissing || viewModel.resumeTooShort {
                        resumeRequiredBanner
                    }

                    // Mode switcher — big, segmented, obvious
                    modeSwitcher

                    // Two-column studio: left = config, right = output
                    HStack(alignment: .top, spacing: LanditSpacing.lg) {
                        configPanel
                            .frame(width: 420)
                        outputPanel
                            .frame(maxWidth: .infinity)
                    }

                    if let error = viewModel.error, !viewModel.resumeMissing && !viewModel.resumeTooShort {
                        errorBanner(error)
                    }

                    // Score results
                    if let result = viewModel.scoreResult {
                        scoreResultsSection(result)
                    }
                }
                .padding(LanditSpacing.xl)
            }
        }
        .frame(minWidth: 880, minHeight: 600)
        .background(Color.landitBg)
        .task {
            await viewModel.loadApplications()
            await viewModel.loadCachedScore()
        }
    }

    // MARK: - Header

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: LanditSpacing.lg) {
            if !isSheet {
                SlothMascot(size: 88, accent: .landitBlue, secondary: .landitPurple)
                    .padding(.leading, LanditSpacing.md)
            }
            VStack(alignment: .leading, spacing: 4) {
                if isSheet {
                    Text("Cover Letter")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                } else {
                    Text("Cover Letter Studio")
                        .font(.landitPageTitle)
                        .foregroundStyle(Color.landitTextPrimary)
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [.landitBlue, .landitPurple],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                        Text("Slow and thoughtful — like our mascot.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                    Text("AI drafts tailored, recruiter-ready letters in seconds, then scores them for tone and relevance.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitTextTertiary)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: LanditSpacing.md)
            if viewModel.showSaved {
                HStack(spacing: LanditSpacing.xs) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.landitGreen)
                    Text("Saved to Documents")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitGreen)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.landitGreen.opacity(0.12))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.landitGreen.opacity(0.3), lineWidth: 1))
                .transition(.scale.combined(with: .opacity))
            }
            if isSheet {
                Button("Close") { dismiss() }
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.landitTextSecondary)
            }
        }
        .padding(LanditSpacing.lg)
        .background(
            LinearGradient(
                colors: [Color.landitBlue.opacity(0.08), Color.landitPurple.opacity(0.04), Color.clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    // MARK: - Resume required banner

    private var resumeRequiredBanner: some View {
        HStack(alignment: .center, spacing: LanditSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.landitYellow.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.landitYellow)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.resumeMissing ? "Your resume is missing" : "Your resume looks too short")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.landitTextPrimary)
                Text(viewModel.resumeMissing
                     ? "The sloth can't draft a cover letter without your experience. Add your resume so the AI can tailor every sentence to you."
                     : "We found only \(viewModel.resumeText.count) characters. Add a fuller resume so the AI has real material to pull from.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: LanditSpacing.md)
            Button {
                AppState.shared.prepareTab = .resume
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.right.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Open Resume")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .buttonStyle(LanditPrimaryButtonStyle())
        }
        .padding(LanditSpacing.md)
        .background(
            LinearGradient(
                colors: [Color.landitYellow.opacity(0.12), Color.landitOrange.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(Color.landitYellow.opacity(0.4), lineWidth: 1)
        )
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.landitRed)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Color.landitTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(LanditSpacing.md)
        .background(Color.landitRed.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(Color.landitRed.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Mode switcher

    private var modeSwitcher: some View {
        HStack(spacing: 0) {
            modeTab(.generate, icon: "sparkles", label: "Generate New", subtitle: "Draft from scratch")
            modeTab(.score, icon: "chart.bar.doc.horizontal", label: "Score Existing", subtitle: "Grade a draft")
        }
        .background(Color.landitCard)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(Color.landitBorder, lineWidth: 1)
        )
    }

    private func modeTab(_ mode: CoverLetterViewModel.CoverLetterMode, icon: String, label: String, subtitle: String) -> some View {
        let isActive = viewModel.mode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                viewModel.mode = mode
            }
        } label: {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(
                        isActive
                            ? AnyShapeStyle(LinearGradient(colors: [.landitBlue, .landitPurple], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(Color.landitTextTertiary)
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(isActive ? Color.landitTextPrimary : Color.landitTextSecondary)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()
            }
            .padding(LanditSpacing.md)
            .background(
                isActive
                    ? AnyShapeStyle(LinearGradient(colors: [Color.landitBlue.opacity(0.12), Color.landitPurple.opacity(0.08)], startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
