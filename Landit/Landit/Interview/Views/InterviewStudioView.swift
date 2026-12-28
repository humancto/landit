import SwiftUI

enum StudioTab: String, CaseIterable {
    case library = "Library"
    case sessions = "Sessions"
    case analytics = "Analytics"

    var icon: String {
        switch self {
        case .library: return "play.rectangle.on.rectangle.fill"
        case .sessions: return "clock.arrow.circlepath"
        case .analytics: return "chart.xyaxis.line"
        }
    }
}

struct InterviewStudioView: View {
    @State private var selectedTab: StudioTab = .library

    var body: some View {
        let db = AppDatabase.shared
        VStack(spacing: 0) {
            // Tab bar
            HStack(spacing: 2) {
                ForEach(StudioTab.allCases, id: \.self) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 12, weight: .medium))
                            Text(tab.rawValue)
                                .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                        }
                        .foregroundStyle(selectedTab == tab ? Color.landitTextPrimary : Color.landitTextSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(selectedTab == tab ? Color.landitPurple.opacity(0.15) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, LanditSpacing.xl)
            .padding(.top, LanditSpacing.md)
            .padding(.bottom, LanditSpacing.sm)

            // Content
            Group {
                switch selectedTab {
                case .library:
                    VideoLibraryView()
                case .sessions:
                    SessionHistoryView(store: SessionStore(database: db))
                case .analytics:
                    AnalyticsView(sessionStore: SessionStore(database: db))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.landitBg)
    }
}
