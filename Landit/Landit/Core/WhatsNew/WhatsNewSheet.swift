import SwiftUI

/// Release notes for the version the user just updated to.
struct WhatsNewSheet: View {
    let notes: ReleaseNotes
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(LanditSpacing.xl)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                    ForEach(Array(notes.sections.enumerated()), id: \.offset) { _, section in
                        sectionView(section)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(LanditSpacing.xl)
            }

            Divider()

            HStack {
                Spacer()
                Button("Continue", action: onDismiss)
                    .buttonStyle(LanditPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
            .padding(LanditSpacing.lg)
        }
        .frame(width: 520, height: 560)
        .background(Color.landitBg)
    }

    private var header: some View {
        HStack(spacing: LanditSpacing.md) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.landitBlue)
                .frame(width: 44, height: 44)
                .background(Color.landitBlue.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))

            VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                Text("What's New in Landit \(notes.version)")
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)
                if let date = notes.date {
                    Text(date)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }
        }
    }

    private func sectionView(_ section: ReleaseNotes.Section) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            if !section.title.isEmpty {
                Text(section.title)
                    .font(.landitSectionHeader)
                    .foregroundStyle(color(for: section.title))
            }
            ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: LanditSpacing.sm) {
                    Circle()
                        .fill(color(for: section.title))
                        .frame(width: 5, height: 5)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(item)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func color(for sectionTitle: String) -> Color {
        switch sectionTitle.lowercased() {
        case "added": return .landitGreen
        case "fixed": return .landitOrange
        case "removed", "security": return .landitRed
        case "deprecated": return .landitYellow
        default: return .landitBlue
        }
    }
}
