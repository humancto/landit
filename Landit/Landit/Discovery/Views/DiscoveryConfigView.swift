import SwiftUI

struct DiscoveryConfigView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedTab: DiscoveryTab = .sources

    enum DiscoveryTab: String, CaseIterable {
        case sources = "Sources"
        case scoring = "Scoring"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Tab bar
            HStack(spacing: 0) {
                ForEach(DiscoveryTab.allCases, id: \.self) { tab in
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { selectedTab = tab }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                            .foregroundStyle(selectedTab == tab ? Color.routeAccent : Color.landitTextSecondary)
                            .padding(.horizontal, LanditSpacing.lg)
                            .padding(.vertical, LanditSpacing.sm)
                            .background(selectedTab == tab ? Color.routeAccent.opacity(0.1) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
                }
                Spacer()
            }
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.top, LanditSpacing.sm)

            switch selectedTab {
            case .sources:
                SourcesConfigView()
            case .scoring:
                ScoringConfigView()
            }
        }
        .background(Color.landitBg)
    }
}
