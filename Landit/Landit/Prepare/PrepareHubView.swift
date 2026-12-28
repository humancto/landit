import SwiftUI

struct PrepareHubView: View {
    private var appState: AppState { AppState.shared }

    var body: some View {
        VStack(spacing: 0) {
            // Tab bar
            HStack(spacing: 0) {
                ForEach(PrepareTab.allCases, id: \.self) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            appState.prepareTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 12, weight: appState.prepareTab == tab ? .semibold : .regular))
                            .foregroundStyle(appState.prepareTab == tab ? Color.landitTextPrimary : Color.landitTextSecondary)
                            .padding(.horizontal, LanditSpacing.md)
                            .padding(.vertical, LanditSpacing.sm)
                            .background(
                                RoundedRectangle(cornerRadius: LanditRadius.sm)
                                    .fill(appState.prepareTab == tab ? Color.accentColor.opacity(0.15) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.vertical, LanditSpacing.sm)
            .background(Color.landitBg)

            Divider().background(Color.landitBorder)

            // Tab content
            Group {
                switch appState.prepareTab {
                case .resume:
                    ResumeView()
                case .coverLetter:
                    CoverLetterView()
                case .notes:
                    NotesView()
                case .files:
                    DocumentsView()
                case .aiAnalysis:
                    AIAnalysisView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.landitBg)
    }
}
