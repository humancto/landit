import SwiftUI

struct AIAnalysisView: View {
    @State private var selectedTab: AnalysisTab = .contracts

    enum AnalysisTab: String, CaseIterable {
        case contracts = "Contracts & NDAs"
        case linkedin = "LinkedIn Profile"
    }

    var body: some View {
        VStack(spacing: 0) {
            AISectionHeader(
                title: "AI Analysis",
                tagline: "Scan contracts, NDAs, and LinkedIn profiles with AI",
                icon: "wand.and.stars",
                tint: .landitPurple
            )
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.top, LanditSpacing.lg)

            HStack(spacing: 0) {
                ForEach(AnalysisTab.allCases, id: \.self) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { selectedTab = tab }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                            .foregroundStyle(selectedTab == tab ? Color.landitBlue : Color.landitTextSecondary)
                            .padding(.horizontal, LanditSpacing.lg)
                            .padding(.vertical, LanditSpacing.sm)
                            .background(selectedTab == tab ? Color.landitBlue.opacity(0.1) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.top, LanditSpacing.sm)

            switch selectedTab {
            case .contracts:
                ContractScannerView()
            case .linkedin:
                LinkedInView()
            }
        }
        .background(Color.landitBg)
    }
}
