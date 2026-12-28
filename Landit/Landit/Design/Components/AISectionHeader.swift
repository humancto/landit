import SwiftUI

/// Reusable page header that leads with the AI value prop for the section.
///
/// Every feature in Landit is AI-native, but without explicit branding the
/// product reads like a generic tracker. This header makes the intelligence
/// impossible to miss: a gradient sparkle tile, a hero title, and a one-line
/// AI tagline underneath. Drop-in replacement for the ad-hoc `VStack` of
/// `Text("Section") / Text(subtitle)` blocks scattered across feature views.
///
/// Usage:
/// ```swift
/// AISectionHeader(
///     title: "Job Discovery",
///     tagline: "AI finds and scores roles across 9 sources",
///     icon: "sparkle.magnifyingglass",
///     tint: .landitGreen
/// )
/// ```
struct AISectionHeader: View {
    let title: String
    let tagline: String
    var icon: String = "sparkles"
    var tint: Color = .landitPurple
    /// Optional trailing content — use for refresh buttons, filter toggles, etc.
    var trailing: AnyView? = nil

    init(
        title: String,
        tagline: String,
        icon: String = "sparkles",
        tint: Color = .landitPurple
    ) {
        self.title = title
        self.tagline = tagline
        self.icon = icon
        self.tint = tint
        self.trailing = nil
    }

    init<Trailing: View>(
        title: String,
        tagline: String,
        icon: String = "sparkles",
        tint: Color = .landitPurple,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.tagline = tagline
        self.icon = icon
        self.tint = tint
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        HStack(alignment: .center, spacing: LanditSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .fill(
                        LinearGradient(
                            colors: [tint, tint.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 44, height: 44)
                    .shadow(color: tint.opacity(0.35), radius: 10, y: 3)
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)
                HStack(spacing: LanditSpacing.xs) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(tagline)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }
            Spacer(minLength: LanditSpacing.md)
            if let trailing {
                trailing
            }
        }
    }
}
