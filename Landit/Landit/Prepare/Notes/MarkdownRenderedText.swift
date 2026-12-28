import SwiftUI

// MARK: - Minimal Markdown Renderer

/// Lightweight Markdown renderer — enough to make the preview feel polished
/// without pulling in a full markdown library. Handles headings, bold,
/// italic, inline code, and bullet lists. Anything more exotic falls through
/// as plain text.
private struct MarkdownRenderedText: View {
    let source: String

    init(_ source: String) { self.source = source }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                renderBlock(block)
            }
        }
    }

    private enum Block {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(String)
        case code(String)
        case blank
    }

    private var blocks: [Block] {
        var out: [Block] = []
        for rawLine in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                out.append(.blank)
            } else if trimmed.hasPrefix("### ") {
                out.append(.heading(level: 3, text: String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                out.append(.heading(level: 2, text: String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                out.append(.heading(level: 1, text: String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                out.append(.bullet(String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("> ") {
                out.append(.paragraph(String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("```") {
                out.append(.code(trimmed))
            } else {
                out.append(.paragraph(trimmed))
            }
        }
        return out
    }

    @ViewBuilder
    private func renderBlock(_ block: Block) -> some View {
        switch block {
        case .blank:
            Color.clear.frame(height: 4)
        case .heading(let level, let text):
            Text(inlineAttributed(text))
                .font(.system(size: headingSize(level), weight: .bold))
                .foregroundStyle(Color.landitTextPrimary)
                .padding(.top, level == 1 ? 8 : 4)
        case .paragraph(let text):
            Text(inlineAttributed(text))
                .font(.system(size: 14))
                .foregroundStyle(Color.landitTextSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet(let text):
            HStack(alignment: .top, spacing: 8) {
                Text("•")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.landitBlue)
                Text(inlineAttributed(text))
                    .font(.system(size: 14))
                    .foregroundStyle(Color.landitTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let text):
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Color.landitGreen)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.landitInput)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 22
        case 2: return 18
        default: return 15
        }
    }

    /// Attempts to use SwiftUI's built-in AttributedString markdown parser for
    /// inline formatting (bold, italic, code, links). Falls back to plain.
    private func inlineAttributed(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}
