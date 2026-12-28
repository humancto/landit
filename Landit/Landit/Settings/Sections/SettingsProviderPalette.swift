import SwiftUI

/// Accent colours for provider rows in Settings, shared by the cloud
/// provider and local AI sections.
enum SettingsProviderPalette {
    static func color(for provider: AIProvider) -> Color {
        switch provider {
        case .anthropic: return Color(red: 0.85, green: 0.45, blue: 0.3)  // coral/orange
        case .openai:    return Color(red: 0.4, green: 0.85, blue: 0.6)   // green
        case .gemini:    return Color(red: 0.35, green: 0.55, blue: 0.95) // blue
        case .groq:      return Color(red: 0.7, green: 0.45, blue: 0.95)  // purple
        case .ollama:    return Color(red: 0.49, green: 0.23, blue: 0.93) // purple
        case .lmStudio:  return Color(red: 0.02, green: 0.71, blue: 0.83) // cyan
        }
    }
}
