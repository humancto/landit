import Foundation

enum ProctorAlert: Sendable, Equatable, Hashable {
    case multipleFaces(count: Int)
    case noFaceDetected
    case darkCamera
    case staticFrame
    case lookingAway

    var message: String {
        switch self {
        case .multipleFaces(let count):
            return "Multiple people detected (\(count) faces). Please ensure you are alone."
        case .noFaceDetected:
            return "No face detected. Please position yourself in front of the camera."
        case .darkCamera:
            return "Camera appears dark or blocked. Please check your camera."
        case .staticFrame:
            return "Camera feed appears frozen. Please check your connection."
        case .lookingAway:
            return "Please maintain eye contact with the camera."
        }
    }

    var severity: AlertSeverity {
        switch self {
        case .multipleFaces: return .high
        case .noFaceDetected: return .medium
        case .darkCamera: return .high
        case .staticFrame: return .medium
        case .lookingAway: return .low
        }
    }
}

enum AlertSeverity: Sendable {
    case low, medium, high
}
