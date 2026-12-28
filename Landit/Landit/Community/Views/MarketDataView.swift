import SwiftUI

struct MarketDataView: View {
    @State private var selectedTab: MarketTab = .benchmarks

    enum MarketTab: String, CaseIterable {
        case benchmarks = "Personal Benchmarks"
        case salary = "Salary Insights"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(MarketTab.allCases, id: \.self) { tab in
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
            case .benchmarks:
                BenchmarksView()
            case .salary:
                InsightsView()
            }
        }
        .background(Color.landitBg)
    }
}
