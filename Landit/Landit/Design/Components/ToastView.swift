import SwiftUI

enum ToastStyle {
    case success
    case error
    case info
    case warning

    var icon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "xmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .success: return .landitGreen
        case .error: return .landitRed
        case .info: return .landitBlue
        case .warning: return .landitYellow
        }
    }
}

struct ToastItem: Identifiable, Equatable {
    let id = UUID()
    let style: ToastStyle
    let message: String
    var duration: TimeInterval = 3.0

    static func == (lhs: ToastItem, rhs: ToastItem) -> Bool {
        lhs.id == rhs.id
    }
}

@MainActor @Observable
final class ToastManager {
    static let shared = ToastManager()

    /// Visible toasts (max 3). Oldest first.
    var toasts: [ToastItem] = []

    /// Backwards-compatible accessor for existing code that reads `currentToast`.
    var currentToast: ToastItem? { toasts.last }

    private static let maxVisible = 3

    /// Set once a restore has committed and the app is about to quit. Writes
    /// that slip in while the "Restore complete" alert is up are rejected by
    /// the restore barrier on purpose; their error toasts would only alarm
    /// the user, so they are dropped (the failures are still logged).
    var suppressesErrors = false

    func show(_ message: String, style: ToastStyle = .info, duration: TimeInterval = 3.0) {
        if suppressesErrors, style == .error || style == .warning { return }
        let item = ToastItem(style: style, message: message, duration: duration)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            toasts.append(item)
            // Evict oldest if over capacity
            if toasts.count > Self.maxVisible {
                toasts.removeFirst(toasts.count - Self.maxVisible)
            }
        }

        let itemId = item.id
        Task {
            try? await Task.sleep(for: .seconds(duration))
            withAnimation(.easeOut(duration: 0.25)) {
                toasts.removeAll { $0.id == itemId }
            }
        }
    }

    func dismiss(_ item: ToastItem) {
        withAnimation(.easeOut(duration: 0.25)) {
            toasts.removeAll { $0.id == item.id }
        }
    }
}

struct ToastOverlay: View {
    let toast: ToastItem

    var body: some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: toast.style.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(toast.style.color)
            Text(toast.message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.landitTextPrimary)
        }
        .padding(.horizontal, LanditSpacing.lg)
        .padding(.vertical, LanditSpacing.md)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.12), radius: 12, x: 0, y: 4)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

struct ToastModifier: ViewModifier {
    var toastManager: ToastManager

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            VStack(spacing: LanditSpacing.xs) {
                ForEach(toastManager.toasts) { toast in
                    ToastOverlay(toast: toast)
                }
            }
            .padding(.top, LanditSpacing.lg)
        }
    }
}

extension View {
    func withToasts() -> some View {
        modifier(ToastModifier(toastManager: .shared))
    }
}
