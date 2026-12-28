import Foundation

enum SupportedLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case english = "English"
    case spanish = "Spanish"
    case french = "French"
    case german = "German"
    case hindi = "Hindi"
    case portuguese = "Portuguese"
    case mandarin = "Mandarin"
    case japanese = "Japanese"

    var id: String { rawValue }
}
