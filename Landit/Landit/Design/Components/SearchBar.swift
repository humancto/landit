import SwiftUI

struct SearchBar: View {
    @Binding var text: String
    var placeholder: String = "Search..."
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(isFocused ? Color.landitBlue : Color.landitTextTertiary)
                .font(.landitBody)
                .animation(.easeInOut(duration: 0.2), value: isFocused)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .focused($isFocused)
            if !text.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        text = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.landitTextTertiary)
                        .font(.landitCaption)
                        .contentShape(Rectangle())
                        .accessibilityLabel("Clear search")
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, LanditSpacing.md)
        .padding(.vertical, LanditSpacing.sm)
        .background(Color.landitInput)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(isFocused ? Color.landitBlue.opacity(0.5) : Color.landitBorder.opacity(0.3), lineWidth: isFocused ? 1.5 : 0.5)
                .animation(.easeInOut(duration: 0.2), value: isFocused)
        )
    }
}
