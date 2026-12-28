import SwiftUI

// MARK: - Colors
// Uses system semantic colors so the app respects macOS Dark Mode / Light Mode.

extension Color {
    // Backgrounds — map to system semantic colors
    static let landitBg = Color(nsColor: .windowBackgroundColor)
    static let landitSidebar = Color(nsColor: .controlBackgroundColor)
    static let landitCard = Color(nsColor: .controlBackgroundColor)
    static let landitCardHover = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
    static let landitInput = Color(nsColor: .textBackgroundColor)

    // Text — map to system semantic text colors
    static let landitTextPrimary = Color(nsColor: .labelColor)
    static let landitTextSecondary = Color(nsColor: .secondaryLabelColor)
    static let landitTextTertiary = Color(nsColor: .tertiaryLabelColor)

    // Each accent doubles as text against the native light and dark surfaces.
    static let landitGreen = adaptive(light: "116546", dark: "70DDB1")
    static let landitBlue = adaptive(light: "2653B6", dark: "92B9FF")
    static let landitYellow = adaptive(light: "805000", dark: "F7CE84")
    static let landitRed = adaptive(light: "AE2E3C", dark: "FF9297")
    static let landitPurple = adaptive(light: "6640AC", dark: "C5A4FF")
    static let landitOrange = adaptive(light: "924209", dark: "FFAE78")
    static let routeAccent = adaptive(light: "4643A7", dark: "B3B4FF")
    static let routeStart = Color(hex: "20254A")
    static let routeEnd = Color(hex: "353265")
    static let routeInk = Color(hex: "F9FAFF")
    static let routeSky = Color(hex: "B7CAFF")
    static let routeGold = Color(hex: "F7CE84")
    static let actionInk = adaptive(light: "FFFFFF", dark: "17172B")

    private static func adaptive(light: String, dark: String) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(Color(hex: isDark ? dark : light))
        })
    }

    // Borders
    static let landitBorder = Color(nsColor: .separatorColor)

    // Hex initializer (still used for accent colors)
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r, g, b: UInt64
        switch hex.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: 1
        )
    }
}

// MARK: - Typography

extension Font {
    static let routeTitle = Font.custom("Georgia-Bold", size: 32, relativeTo: .largeTitle)
    static let landitBody = Font.system(size: 13)
    static let landitMono = Font.system(size: 11, design: .monospaced)
    static let landitSectionHeader = Font.system(size: 15, weight: .semibold)
    static let landitPageTitle = Font.system(size: 22, weight: .bold)
    static let landitSubtitle = Font.system(size: 17, weight: .semibold)
    static let landitHeroNumber = Font.system(size: 32, weight: .bold)
    static let landitCaption = Font.system(size: 11)
    static let landitSmall = Font.system(size: 12)
    static let landitLabel = Font.system(size: 11, weight: .medium)
}

// MARK: - Spacing

enum LanditSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

// MARK: - Corner Radius

enum LanditRadius {
    static let sm: CGFloat = 4
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    static let xl: CGFloat = 16
}
