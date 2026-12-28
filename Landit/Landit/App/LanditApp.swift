import SwiftUI

@main
struct LanditApp: App {
    private let appState = AppState.shared
    private let scheduler = BackgroundScheduler.shared
    private let notificationManager = NotificationManager.shared

    var body: some Scene {
        WindowGroup {
            RootWindowView()
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1200, height: 800)

        Settings {
            SettingsView()
                // appState accessed via AppState.shared
                // scheduler is accessed via BackgroundScheduler.shared
        }
    }
}

/// The main window's content. A View (not the App body) so each window gets its
/// own host ID and the system `controlActiveState` for the root sheet.
private struct RootWindowView: View {
    private let appState = AppState.shared
    private let scheduler = BackgroundScheduler.shared
    private let coordinator = RootSheetCoordinator.shared

    @State private var windowHostID = UUID()
    @Environment(\.controlActiveState) private var controlActiveState

    private var desiredRootSheet: RootSheet? {
        RootSheet.desired(
            whatsNewPending: WhatsNewPresenter.shared.isPending,
            weeklyPending: WeeklyReviewPresenter.shared.isPending,
            showSplash: appState.showSplash,
            isOnboardingComplete: appState.isOnboardingComplete
        )
    }

    private func reconcileRootSheet() {
        coordinator.reconcile(
            desired: desiredRootSheet,
            host: windowHostID,
            hostIsKey: controlActiveState == .key
        )
    }

    var body: some View {
        ZStack {
            // Main app — only instantiated after onboarding completes.
            // This defers all store creation, ValueObservations, and
            // background tasks until the user has finished setup.
            if appState.isOnboardingComplete {
                ContentView()
                    .transition(.opacity)
            } else {
                OnboardingView(isComplete: Binding(
                    get: { appState.isOnboardingComplete },
                    set: { newValue in
                        withAnimation(.easeInOut(duration: 0.4)) {
                            appState.isOnboardingComplete = newValue
                        }
                    }
                ))
                .transition(.asymmetric(
                    insertion: .opacity,
                    removal: .opacity.combined(with: .scale(scale: 1.02))
                ))
                .zIndex(10)
            }

            // Launch splash — icon flies up like a rocket then dissolves
            if appState.showSplash {
                LaunchSplashView()
                    .transition(.opacity)
                    .zIndex(20)
            }
        }
        // appState accessed via AppState.shared
        // scheduler is accessed via BackgroundScheduler.shared
        .withToasts()
        // One root sheet for What's New (once per version, after the splash) and
        // the week in review (KIN-28). RootSheetCoordinator sequences them and
        // limits the presentation to the key window.
        .sheet(item: Binding(
            get: { coordinator.hostID == windowHostID ? coordinator.presented : nil },
            set: { if $0 == nil { coordinator.userDismissed() } }
        ), onDismiss: {
            coordinator.didDismiss()
            reconcileRootSheet()
        }) { sheet in
            switch sheet {
            case .whatsNew:
                if let notes = WhatsNewPresenter.shared.notes {
                    WhatsNewSheet(notes: notes, onDismiss: { WhatsNewPresenter.shared.dismiss() })
                }
            case .weeklyReview:
                WeeklyReviewSheet()
            }
        }
        .onChange(of: desiredRootSheet) { reconcileRootSheet() }
        .onChange(of: controlActiveState) { reconcileRootSheet() }
        .onChange(of: coordinator.settling) { reconcileRootSheet() }
        .onDisappear { coordinator.hostDisappeared(windowHostID) }
        .preferredColorScheme(appState.isDarkMode ? .dark : .light)
        .frame(minWidth: 900, minHeight: 600)
        .task {
            reconcileRootSheet()

            // Start background scheduler only when onboarding is already done.
            // The onboarding Done step calls BackgroundScheduler.shared.startAll()
            // after finishing, so first-run users are also covered.
            if appState.isOnboardingComplete {
                scheduler.startAll()
                // Fire-and-forget so Sparkle and model detection don't
                // wait for quick_check on a large database.
                Task { await DataSafetyMonitor.shared.runLaunchCheck() }
            }

            // Initialise Sparkle only in a distribution bundle. Local
            // ad-hoc builds deliberately omit the production feed so a
            // developer build can never update itself from production.
            if Bundle.main.object(forInfoDictionaryKey: "LanditDistribution") as? Bool == true {
                UpdateManager.shared.start()
            }

            // Detect local AI providers (Ollama, LM Studio) so model
            // pickers show only actually-installed models from the start.
            // Short timeouts; the result also feeds onboarding's AI step.
            await LocalAIProbe.shared.probe()
        }
        // First-run users: onboarding saves the profile before flipping
        // this flag, so the check never races that write.
        .onChange(of: appState.isOnboardingComplete) { _, done in
            if done {
                Task { await DataSafetyMonitor.shared.runLaunchCheck() }
            }
        }
        .alert(
            DataSafetyMonitor.shared.alertTitle,
            isPresented: Binding(
                get: { DataSafetyMonitor.shared.showIntegrityAlert },
                set: { DataSafetyMonitor.shared.showIntegrityAlert = $0 }
            )
        ) {
            Button("Restore a Backup…") {
                NotificationCenter.default.post(name: .navigateToSection, object: SidebarSection.settings)
            }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text(DataSafetyMonitor.shared.alertMessage)
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToSection)) { notification in
            if let section = notification.object as? SidebarSection {
                appState.selectedSection = section
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            scheduler.stopAll()
        }
    }
}
