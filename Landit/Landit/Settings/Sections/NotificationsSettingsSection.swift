import SwiftUI

/// Notification permission state and per-category toggles, including the
/// weekly review reminder.
struct NotificationsSettingsSection: View {
    var body: some View {
        let nm = NotificationManager.shared
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Text("Notifications")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                if nm.isAuthorized {
                    HStack(spacing: LanditSpacing.sm) {
                        HStack(spacing: LanditSpacing.xs) {
                            Circle().fill(Color.landitGreen).frame(width: 6, height: 6)
                            Text("Enabled")
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitGreen)
                        }
                        Button("Send test") {
                            nm.sendTestNotification()
                        }
                        .buttonStyle(LanditGhostButtonStyle())
                        .font(.landitCaption)
                    }
                } else if nm.authorizationStatus == .denied {
                    Button {
                        nm.openSystemNotificationSettings()
                    } label: {
                        Label("Open System Settings", systemImage: "gear")
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                } else {
                    Button {
                        Task { await nm.requestAuthorization() }
                    } label: {
                        Label("Enable Notifications", systemImage: "bell.badge")
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                }
            }

            if let err = nm.lastError, !nm.isAuthorized {
                HStack(alignment: .top, spacing: LanditSpacing.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitYellow)
                    Text(err)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .padding(LanditSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.landitYellow.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
            }

            if nm.isAuthorized {
                Toggle("New jobs discovered", isOn: Binding(
                    get: { nm.discoveryNotifications },
                    set: { nm.discoveryNotifications = $0 }
                ))
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .toggleStyle(.switch)

                Toggle("Follow-up reminders", isOn: Binding(
                    get: { nm.followUpNotifications },
                    set: { nm.followUpNotifications = $0 }
                ))
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .toggleStyle(.switch)

                Toggle("Ghost detection alerts", isOn: Binding(
                    get: { nm.ghostNotifications },
                    set: { nm.ghostNotifications = $0 }
                ))
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .toggleStyle(.switch)

                Toggle("Interview countdown reminders", isOn: Binding(
                    get: { nm.countdownNotifications },
                    set: { nm.countdownNotifications = $0 }
                ))
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .toggleStyle(.switch)

                Toggle("Weekly review (Sundays, 6 pm)", isOn: Binding(
                    get: { nm.weeklyReviewNotifications },
                    set: { nm.weeklyReviewNotifications = $0 }
                ))
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .toggleStyle(.switch)
            } else {
                Text("Enable notifications to get reminders for follow-ups, interviews, and new job matches.")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
        .landitCard()
    }
}
