import SwiftUI
import AVFoundation

/// NSViewRepresentable wrapper for AVCaptureVideoPreviewLayer.
struct CameraPreviewView: NSViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        previewLayer.frame = view.bounds
        view.layer = previewLayer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        previewLayer.frame = nsView.bounds
    }
}

/// The live audio/video interview view, presented as a sheet.
struct LiveInterviewView: View {
    let config: InterviewConfig
    @State private var viewModel: LiveInterviewViewModel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let viewModel {
                liveSessionContent(viewModel)
            } else {
                ProgressView("Initializing...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 800, minHeight: 600)
        .background(Color.landitBg)
        .task {
            let keychain = KeychainService()
            guard let apiKey = try? keychain.getAPIKey(for: .gemini) else { return }
            let vm = LiveInterviewViewModel(config: config, apiKey: apiKey)
            viewModel = vm
            await vm.startSession()
        }
        .onDisappear {
            if let vm = viewModel,
               vm.state == .connecting || vm.state == .active || vm.state == .ending {
                Task { await vm.endSession() }
            }
        }
    }

    @ViewBuilder
    private func liveSessionContent(_ vm: LiveInterviewViewModel) -> some View {
        VStack(spacing: 0) {
            // Header bar
            headerBar(vm)

            Divider()

            // Main content
            HStack(spacing: 0) {
                if config.mode == .audioVideo {
                    // Camera preview (left panel)
                    cameraPanel(vm)
                        .frame(width: 320)
                    Divider()
                }

                // Transcript (right panel / full width for audio-only)
                transcriptPanel(vm)
            }

            Divider()

            // Audio levels
            audioLevelBar(vm)

            Divider()

            // Controls
            controlBar(vm)
        }
    }

    // MARK: - Header

    private func headerBar(_ vm: LiveInterviewViewModel) -> some View {
        HStack {
            HStack(spacing: LanditSpacing.sm) {
                Circle()
                    .fill(stateColor(vm.state))
                    .frame(width: 8, height: 8)
                Text("Sarah")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Text("· \(config.type.displayName) Interview")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitTextSecondary)
            }

            Spacer()

            // Recording indicator
            if vm.isRecording {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.landitRed)
                        .frame(width: 7, height: 7)
                        .opacity(vm.state == .active ? 1 : 0.4)
                    Text("REC")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.landitRed)
                }
            }

            // Connection health
            HStack(spacing: 4) {
                Circle()
                    .fill(healthColor(vm.connectionHealth))
                    .frame(width: 6, height: 6)
                Text(vm.connectionHealth.rawValue.capitalized)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
            }

            // Elapsed time
            Text(vm.elapsedTimeFormatted)
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.landitTextSecondary)
                .padding(.horizontal, LanditSpacing.md)

            // End button
            Button {
                Task { await vm.endSession() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 12))
                    Text("End")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, LanditSpacing.lg)
                .padding(.vertical, LanditSpacing.sm)
                .background(Color.landitRed)
                .cornerRadius(LanditRadius.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(vm.state != .active)
        }
        .padding(.horizontal, LanditSpacing.lg)
        .padding(.vertical, LanditSpacing.md)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Camera Panel

    private func cameraPanel(_ vm: LiveInterviewViewModel) -> some View {
        VStack(spacing: 0) {
            if let layer = vm.cameraPreviewLayer, vm.isCameraOn {
                CameraPreviewView(previewLayer: layer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .cornerRadius(LanditRadius.md)
                    .overlay(alignment: .bottom) {
                        // Proctor alerts
                        if !vm.proctorAlerts.isEmpty {
                            VStack(spacing: 2) {
                                ForEach(vm.proctorAlerts, id: \.self) { alert in
                                    Text(alert.message)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(alertColor(alert).opacity(0.85))
                                        .cornerRadius(4)
                                }
                            }
                            .padding(LanditSpacing.sm)
                        }
                    }
            } else {
                VStack(spacing: LanditSpacing.md) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 32))
                        .foregroundStyle(Color.landitTextTertiary)
                    Text("Camera Off")
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.landitCard)
                .cornerRadius(LanditRadius.md)
            }
        }
        .padding(LanditSpacing.md)
    }

    // MARK: - Transcript Panel

    private func transcriptPanel(_ vm: LiveInterviewViewModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Transcript")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.landitTextTertiary)
                .padding(.horizontal, LanditSpacing.lg)
                .padding(.top, LanditSpacing.md)
                .padding(.bottom, LanditSpacing.sm)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: LanditSpacing.md) {
                        ForEach(vm.transcriptEntries) { entry in
                            transcriptRow(entry)
                        }

                        // Current partial speech
                        if !vm.currentAISpeech.isEmpty {
                            partialSpeechRow(role: "model", text: vm.currentAISpeech)
                        }
                        if !vm.currentUserSpeech.isEmpty {
                            partialSpeechRow(role: "user", text: vm.currentUserSpeech)
                        }

                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, LanditSpacing.lg)
                    .padding(.bottom, LanditSpacing.md)
                }
                .onChange(of: vm.transcriptEntries.count) { _, _ in
                    withAnimation {
                        proxy.scrollTo("bottom")
                    }
                }
                .onChange(of: vm.currentUserSpeech) { _, _ in
                    proxy.scrollTo("bottom")
                }
                .onChange(of: vm.currentAISpeech) { _, _ in
                    proxy.scrollTo("bottom")
                }
            }

            // Status messages
            if case .connecting = vm.state {
                statusBanner("Connecting to AI interviewer...", color: .landitBlue)
            } else if case .ended = vm.state {
                VStack(spacing: LanditSpacing.md) {
                    if vm.isGeneratingFeedback {
                        HStack(spacing: LanditSpacing.sm) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Analyzing your interview in the background...")
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                    }
                    if vm.feedbackGenerated {
                        statusBanner("Interview complete! Feedback saved.", color: .landitGreen)
                    } else {
                        statusBanner("Interview ended. You can close this window.", color: .landitBlue)
                    }
                    if vm.feedbackGenerated, let s = vm.sessionResult { ScorecardShareButtons(session: s) }
                    Button("Close") { dismiss() }
                        .buttonStyle(LanditPrimaryButtonStyle())
                }
            } else if case .error(let msg) = vm.state {
                statusBanner(msg, color: .landitRed)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func transcriptRow(_ entry: LiveTranscriptEntry) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.sm) {
            Text(entry.role == "model" ? "Sarah" : "You")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(entry.role == "model" ? Color.landitGreen : Color.landitBlue)
                .frame(width: 40, alignment: .trailing)

            Text(entry.text)
                .font(.system(size: 13))
                .foregroundStyle(Color.landitTextPrimary)
                .textSelection(.enabled)
        }
    }

    private func partialSpeechRow(role: String, text: String) -> some View {
        HStack(alignment: .top, spacing: LanditSpacing.sm) {
            Text(role == "model" ? "Sarah" : "You")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle((role == "model" ? Color.landitGreen : Color.landitBlue).opacity(0.6))
                .frame(width: 40, alignment: .trailing)

            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Color.landitTextSecondary)
                .italic()
        }
    }

    private func statusBanner(_ text: String, color: Color) -> some View {
        HStack {
            Spacer()
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(color)
            Spacer()
        }
        .padding(.vertical, LanditSpacing.sm)
        .background(color.opacity(0.08))
    }

    // MARK: - Audio Level Bar

    private func audioLevelBar(_ vm: LiveInterviewViewModel) -> some View {
        HStack(spacing: LanditSpacing.xl) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: vm.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(vm.isMuted ? Color.landitRed : Color.landitBlue)
                ProgressView(value: Double(vm.isMuted ? 0 : vm.userAudioLevel), total: 1.0)
                    .tint(Color.landitBlue)
                    .frame(maxWidth: .infinity)
            }

            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "waveform")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitGreen)
                ProgressView(value: Double(vm.aiAudioLevel), total: 1.0)
                    .tint(Color.landitGreen)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, LanditSpacing.xl)
        .padding(.vertical, LanditSpacing.sm)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Control Bar

    private func controlBar(_ vm: LiveInterviewViewModel) -> some View {
        HStack {
            // Mute toggle
            controlButton(
                icon: vm.isMuted ? "mic.slash.fill" : "mic.fill",
                label: vm.isMuted ? "Unmute" : "Mute",
                isActive: !vm.isMuted,
                activeColor: .landitBlue
            ) {
                vm.toggleMute()
            }

            // Camera toggle (only in video mode)
            if config.mode == .audioVideo {
                controlButton(
                    icon: vm.isCameraOn ? "video.fill" : "video.slash.fill",
                    label: vm.isCameraOn ? "Camera On" : "Camera Off",
                    isActive: vm.isCameraOn,
                    activeColor: .landitGreen
                ) {
                    vm.toggleCamera()
                }
            }

            Spacer()

            // Transcript count
            Text("\(vm.transcriptEntries.count) exchanges")
                .font(.system(size: 11))
                .foregroundStyle(Color.landitTextTertiary)
        }
        .padding(.horizontal, LanditSpacing.lg)
        .padding(.vertical, LanditSpacing.md)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func controlButton(icon: String, label: String, isActive: Bool, activeColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundStyle(isActive ? activeColor : Color.landitRed)
                Text(label)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.landitTextTertiary)
            }
            .frame(width: 60, height: 44)
            .background(isActive ? activeColor.opacity(0.1) : Color.landitRed.opacity(0.1))
            .cornerRadius(LanditRadius.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func stateColor(_ state: LiveInterviewViewModel.SessionState) -> Color {
        switch state {
        case .idle: return Color.landitTextTertiary
        case .connecting: return Color.landitYellow
        case .active: return Color.landitGreen
        case .ending: return Color.landitPurple
        case .ended: return Color.landitBlue
        case .error: return Color.landitRed
        }
    }

    private func healthColor(_ health: GeminiLiveClient.ConnectionHealth) -> Color {
        switch health {
        case .good: return Color.landitGreen
        case .fair: return Color.landitYellow
        case .poor: return Color.landitRed
        }
    }

    private func alertColor(_ alert: ProctorAlert) -> Color {
        switch alert.severity {
        case .low: return Color.landitYellow
        case .medium: return Color.landitOrange
        case .high: return Color.landitRed
        }
    }
}
