import SwiftUI

/// A beautiful, human-friendly error screen that replaces raw error messages.
/// Shows the Moon Astronaut mascot with a gentle message and actionable buttons.
///
/// Usage:
/// ```swift
/// GracefulErrorView(
///     message: "We couldn't load your jobs right now",
///     details: error.localizedDescription,  // optional, shown in disclosure
///     retryAction: { await loadJobs() },
///     goBackAction: { appState.selectedSection = .dashboard }
/// )
/// ```
struct GracefulErrorView: View {
    let message: String
    var details: String? = nil
    var retryAction: (() async -> Void)? = nil
    var goBackAction: (() -> Void)? = nil
    var goBackLabel: String = "Go Back"

    @State private var appeared = false
    @State private var showDetails = false
    @State private var isRetrying = false

    var body: some View {
        VStack(spacing: LanditSpacing.xl) {
            MoonAstronautMascot(size: 160)
                .frame(width: 160, height: 160)

            VStack(spacing: LanditSpacing.sm) {
                Text("Oops, a little hiccup")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.landitTextPrimary)

                Text(message)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            // Action buttons
            HStack(spacing: LanditSpacing.md) {
                if let goBackAction {
                    Button(goBackLabel, action: goBackAction)
                        .buttonStyle(LanditSecondaryButtonStyle())
                }

                if let retryAction {
                    Button {
                        Task {
                            isRetrying = true
                            await retryAction()
                            isRetrying = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isRetrying {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text("Try Again")
                        }
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                    .disabled(isRetrying)
                }
            }

            // Optional technical details (collapsed by default)
            if let details, !details.isEmpty {
                DisclosureGroup(isExpanded: $showDetails) {
                    Text(details)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.landitTextTertiary)
                        .textSelection(.enabled)
                        .padding(LanditSpacing.sm)
                        .frame(maxWidth: 400, alignment: .leading)
                        .background(Color.landitInput.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                } label: {
                    Text("Technical details")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.landitTextTertiary)
                }
                .frame(maxWidth: 400)
            }
        }
        .padding(LanditSpacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 12)
        .onAppear {
            withAnimation(.easeOut(duration: 0.5).delay(0.1)) {
                appeared = true
            }
        }
    }
}

/// Inline error banner — less dramatic than GracefulErrorView, for sections
/// within a larger view that failed to load. Shows a compact message with retry.
struct InlineErrorBanner: View {
    let message: String
    var retryAction: (() async -> Void)? = nil
    @State private var isRetrying = false

    var body: some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.landitYellow)

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.landitTextSecondary)
                .lineLimit(2)

            Spacer()

            if let retryAction {
                Button {
                    Task {
                        isRetrying = true
                        await retryAction()
                        isRetrying = false
                    }
                } label: {
                    if isRetrying {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Retry")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.landitBlue)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isRetrying)
            }
        }
        .padding(LanditSpacing.md)
        .background(Color.landitYellow.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(Color.landitYellow.opacity(0.2), lineWidth: 1)
        )
    }
}

#Preview("GracefulErrorView") {
    GracefulErrorView(
        message: "We couldn't load your jobs right now. Check your connection and try again.",
        details: "Error: Connection timeout after 30s — api.example.com:443",
        retryAction: { try? await Task.sleep(for: .seconds(2)) },
        goBackAction: {}
    )
    .frame(width: 600, height: 500)
    .background(Color.landitBg)
}

#Preview("InlineErrorBanner") {
    VStack(spacing: 20) {
        InlineErrorBanner(
            message: "Couldn't load interview analytics",
            retryAction: { try? await Task.sleep(for: .seconds(1)) }
        )
        InlineErrorBanner(message: "Discovery sources temporarily unavailable")
    }
    .padding()
    .frame(width: 400)
    .background(Color.landitBg)
}
