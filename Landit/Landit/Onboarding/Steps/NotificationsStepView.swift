import SwiftUI
import UserNotifications

// MARK: - Step 4: Notifications

struct NotificationsStepView: View {
    @Bindable var vm: OnboardingViewModel
    @State private var appeared = false
    private let nm = NotificationManager.shared

    private let notifItems: [(String, String, String)] = [
        ("bell.badge.fill",          "New job matches",          "Alerts when discovery finds roles matching your profile"),
        ("exclamationmark.bubble.fill", "Follow-up reminders",   "Nudges when it's time to follow up on applications"),
        ("ghost.fill",               "Ghost detection",          "Flags applications that went silent after 14+ days"),
        ("calendar.badge.clock",     "Interview countdowns",     "Reminders before scheduled interviews"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xl) {
            OnboardingChrome.stepHeader(
                mascot: AnyView(FoxMascot(size: 72, accent: .landitOrange)),
                title: "Stay in the loop",
                subtitle: "Let Landit tap you when something needs your attention."
            )

            VStack(alignment: .leading, spacing: LanditSpacing.md) {
                if nm.isAuthorized {
                    // Authorised — show toggles
                    ForEach(notifItems, id: \.0) { icon, label, desc in
                        notifRow(icon: icon, label: label, desc: desc)
                    }
                } else if nm.authorizationStatus == .denied {
                    // Denied — deep-link to System Settings
                    deniedBanner
                } else {
                    // Not yet requested
                    permissionRequestCard
                }
            }
            .landitCard()
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 10)
            .animation(.easeOut(duration: 0.45).delay(0.15), value: appeared)
        }
        .padding(.horizontal, LanditSpacing.xxl)
        .onAppear { appeared = true }
    }

    // Toggles shown after permission is granted
    private func notifRow(icon: String, label: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.landitOrange.opacity(0.12))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.landitOrange)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.landitTextPrimary)
                Text(desc)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
            }

            Spacer()

            Toggle("", isOn: notifBinding(for: label))
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.vertical, LanditSpacing.xs)
    }

    private func notifBinding(for label: String) -> Binding<Bool> {
        switch label {
        case "New job matches":     return Binding(get: { nm.discoveryNotifications }, set: { nm.discoveryNotifications = $0 })
        case "Follow-up reminders": return Binding(get: { nm.followUpNotifications }, set: { nm.followUpNotifications = $0 })
        case "Ghost detection":     return Binding(get: { nm.ghostNotifications }, set: { nm.ghostNotifications = $0 })
        case "Interview countdowns": return Binding(get: { nm.countdownNotifications }, set: { nm.countdownNotifications = $0 })
        default: return .constant(false)
        }
    }

    // Request banner shown on first visit
    private var permissionRequestCard: some View {
        VStack(spacing: LanditSpacing.lg) {
            VStack(spacing: LanditSpacing.sm) {
                ForEach(notifItems, id: \.0) { icon, label, desc in
                    HStack(spacing: LanditSpacing.md) {
                        Image(systemName: icon)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.landitOrange)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(label)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.landitTextPrimary)
                            Text(desc)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.landitTextTertiary)
                        }
                        Spacer()
                    }
                }
            }

            Button {
                Task {
                    await nm.requestAuthorization()
                }
            } label: {
                Label("Enable Notifications", systemImage: "bell.badge.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(LanditPrimaryButtonStyle())

            Button("Skip for now") {
                withAnimation(.spring(duration: 0.35)) { vm.advance() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Color.landitTextTertiary)
            .contentShape(Rectangle())
        }
    }

    private var deniedBanner: some View {
        VStack(spacing: LanditSpacing.md) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.landitYellow)
                Text("Notifications are blocked in System Settings.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitTextSecondary)
            }
            Button {
                nm.openSystemNotificationSettings()
            } label: {
                Label("Open System Settings", systemImage: "gear")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(LanditSecondaryButtonStyle())
        }
    }
}
