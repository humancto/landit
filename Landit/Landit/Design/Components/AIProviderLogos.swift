import SwiftUI
import AppKit

// MARK: - Provider Logo View
// Official SVG data embedded directly — no Bundle.module needed

struct AIProviderLogoView: View {
    let provider: AIProvider
    let size: CGFloat

    init(_ provider: AIProvider, size: CGFloat = 16) {
        self.provider = provider
        self.size = size
    }

    var body: some View {
        Group {
            if let nsImage = renderSVG() {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: provider.symbolName)
                    .font(.system(size: size * 0.75, weight: .semibold))
            }
        }
        .frame(width: size, height: size)
    }

    private func renderSVG() -> NSImage? {
        guard let svg = svgData, let data = svg.data(using: .utf8) else { return nil }
        guard let image = NSImage(data: data) else { return nil }
        image.size = NSSize(width: size, height: size)
        return image
    }

    private var svgData: String? {
        switch provider {
        case .anthropic: return Self.anthropicSVG
        case .openai: return Self.openaiSVG
        case .gemini: return Self.geminiSVG
        case .groq: return Self.groqSVG
        case .ollama, .lmStudio: return nil // use SF Symbol fallback
        }
    }

    // MARK: - Anthropic (Simple Icons — official "A" mark)
    private static let anthropicSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="64" height="64">\
    <path fill="#D4A27F" d="M17.3041 3.541h-3.6718l6.696 16.918H24Zm-10.6082 0L0 20.459h3.7442\
    l1.3693-3.5527h7.0052l1.3693 3.5528h3.7442L10.5363 3.5409Zm-.3712 10.2232 2.2914-5.9456 \
    2.2914 5.9456Z"/></svg>
    """

    // MARK: - OpenAI (Bootstrap Icons — official hexagonal knot)
    private static let openaiSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" width="64" height="64">\
    <path fill="#FFFFFF" d="M14.949 6.547a3.94 3.94 0 0 0-.348-3.273 4.11 4.11 0 0 0-4.4-1.934\
     4.1 4.1 0 0 0-1.126-1.613 4.15 4.15 0 0 0-2.118-.114 4.1 4.1 0 0 0-1.891.948 4.04 4.04 \
    0 0 0-1.158 1.753 4.1 4.1 0 0 0-1.563.679 4 4 0 0 0-1.14 1.253 3.99 3.99 0 0 0 .502 4.731\
     3.94 3.94 0 0 0 .346 3.274 4.11 4.11 0 0 0 4.402 1.933c.382.425.852.764 1.377.995.526.231\
     1.095.35 1.67.346 1.78.002 3.358-1.132 3.901-2.804a4.1 4.1 0 0 0 1.563-.68 4 4 0 0 0 \
    1.14-1.253 3.99 3.99 0 0 0-.506-4.716m-6.097 8.406a3.05 3.05 0 0 1-1.945-.694l.096-.054 \
    3.23-1.838a.53.53 0 0 0 .265-.455v-4.49l1.366.778q.02.011.025.035v3.722c-.003 1.653-1.361\
     2.992-3.037 2.996m-6.53-2.75a2.95 2.95 0 0 1-.36-2.01l.095.057L5.29 12.09a.53.53 0 0 0\
     .527 0l3.949-2.246v1.555a.05.05 0 0 1-.022.041L6.473 13.3c-1.454.826-3.311.335-4.15-1.098\
    m-.85-6.94A3.02 3.02 0 0 1 3.07 3.949v3.785a.51.51 0 0 0 .262.451l3.93 2.237-1.366.779a.05\
    .05 0 0 1-.048 0L2.585 9.342a2.98 2.98 0 0 1-1.113-4.094zm11.216 2.571L8.747 5.576l1.362\
    -.776a.05.05 0 0 1 .048 0l3.265 1.86a3 3 0 0 1 1.173 1.207 2.96 2.96 0 0 1-.27 3.2 3.05 \
    3.05 0 0 1-1.36.997V8.279a.52.52 0 0 0-.276-.445m1.36-2.015-.097-.057-3.226-1.855a.53.53 \
    0 0 0-.53 0L6.249 6.153V4.598a.04.04 0 0 1 .019-.04L9.533 2.7a3.07 3.07 0 0 1 3.257.139c\
    .474.325.843.778 1.066 1.303.223.526.289 1.103.191 1.664zM5.503 8.575 4.139 7.8a.05.05 0 \
    0 1-.026-.037V4.049c0-.57.166-1.127.476-1.607s.752-.864 1.275-1.105a3.08 3.08 0 0 1 \
    3.234.41l-.096.054-3.23 1.838a.53.53 0 0 0-.265.455zm.742-1.577 1.758-1 1.762 1v2l-1.755 \
    1-1.762-1z"/></svg>
    """

    // MARK: - Gemini (Simple Icons — official 4-pointed star)
    private static let geminiSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="64" height="64">\
    <path fill="#8E75B2" d="M11.04 19.32Q12 21.51 12 24q0-2.49.93-4.68.96-2.19 2.58-3.81t3.81\
    -2.55Q21.51 12 24 12q-2.49 0-4.68-.93a12.3 12.3 0 0 1-3.81-2.58 12.3 12.3 0 0 1-2.58-3.81\
    Q12 2.49 12 0q0 2.49-.96 4.68-.93 2.19-2.55 3.81a12.3 12.3 0 0 1-3.81 2.58Q2.49 12 0 12q\
    2.49 0 4.68.96 2.19.93 3.81 2.55t2.55 3.81"/></svg>
    """

    // MARK: - Groq (Wikimedia Commons — official "G" with descender)
    private static let groqSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="-1 32 38 58" width="64" height="64">\
    <path fill="#F04D22" d="M17.77,34.048C7.971,34.048,0,42.019,0,51.817s7.971,17.77,17.77,17.77\
    h5.844v-6.664H17.77c-6.124,0-11.106-4.982-11.106-11.106s4.982-11.106,11.106-11.106s11.132,\
    4.982,11.132,11.106l0,0v16.365l0,0c0,6.084-4.954,11.039-11.023,11.103c-2.904-0.024-5.681\
    -1.191-7.729-3.25l-4.712,4.712c3.266,3.283,7.691,5.151,12.321,5.201v0.003c0.04,0,0.08,0,\
    0.119,0h0.125v-0.003c9.659-0.131,17.48-8.005,17.525-17.686l0.006-16.881C35.302,41.785,\
    27.422,34.048,17.77,34.048z"/></svg>
    """
}
