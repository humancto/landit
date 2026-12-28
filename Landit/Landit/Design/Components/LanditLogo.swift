import SwiftUI
import AppKit

/// Landit app icon rendered as a SwiftUI Image.
///
/// Pulls directly from `NSApp.applicationIconImage`, which is the real icon
/// baked into the running bundle (`AppIcon.icns`). This avoids having to ship
/// a separate PNG resource and guarantees the in-app mark matches the Dock /
/// Finder mark exactly.
///
/// Falls back to a sparkle SF Symbol if the app icon isn't available (e.g.
/// during SwiftUI previews where `NSApp` hasn't finished launching).
struct LanditLogo: View {
    var size: CGFloat = 44
    var cornerRadius: CGFloat? = nil

    var body: some View {
        let radius = cornerRadius ?? (size * 0.225) // matches macOS squircle ratio
        Group {
            if let icon = NSApp?.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                // Preview / early-launch fallback
                ZStack {
                    RoundedRectangle(cornerRadius: radius)
                        .fill(
                            LinearGradient(
                                colors: [Color.landitBlue, Color.landitPurple],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "sparkles")
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}
