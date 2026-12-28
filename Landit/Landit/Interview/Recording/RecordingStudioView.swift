import SwiftUI
import AVFoundation

/// Loom-style recording studio for interview practice and presentations.
struct RecordingStudioView: View {
    @Bindable private var vm = RecordingStudioViewModel.shared

    var body: some View {
        VStack(spacing: 0) {
            // Header
            header

            ScrollView {
                VStack(spacing: LanditSpacing.lg) {
                    // Preview + Settings
                    HStack(alignment: .top, spacing: LanditSpacing.lg) {
                        previewPanel
                        settingsPanel
                    }

                    // Mic level
                    micLevelBar

                    // Controls
                    controlBar

                    // Error message
                    if let error = vm.errorMessage {
                        errorBanner(error)
                    }
                }
                .padding(LanditSpacing.lg)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.landitBg)
        .task {
            vm.startPreview()
        }
        .onDisappear {
            vm.cleanup()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Text("Recording Studio")
                .font(.landitPageTitle)
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
            if vm.state == .recording || vm.state == .paused {
                recordingIndicator
            }
        }
        .padding(.horizontal, LanditSpacing.lg)
        .padding(.vertical, LanditSpacing.md)
    }

    // MARK: - Preview Panel

    private var previewPanel: some View {
        ZStack {
            // Camera preview or placeholder
            if vm.needsCamera, let layer = vm.cameraEngine.previewLayer {
                CameraPreviewView(previewLayer: layer)
            } else if vm.needsScreen {
                VStack(spacing: LanditSpacing.md) {
                    Image(systemName: "rectangle.dashed.badge.record")
                        .font(.system(size: 48))
                        .foregroundStyle(Color.landitTextTertiary)
                    Text("Screen will be captured")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                    if !vm.screenCaptureEngine.permissionGranted {
                        Button("Grant Permission") {
                            Task { await vm.refreshScreenContent() }
                        }
                        .buttonStyle(LanditSecondaryButtonStyle())
                    }
                }
            } else {
                VStack(spacing: LanditSpacing.md) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 48))
                        .foregroundStyle(Color.landitTextTertiary)
                    Text("No preview available")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }

            // Countdown overlay
            if vm.state == .countdown {
                countdownOverlay
            }

            // Recording indicator overlay
            if vm.state == .recording {
                VStack {
                    HStack {
                        recordingBadge
                        Spacer()
                    }
                    .padding(LanditSpacing.md)
                    Spacer()
                }
            }

            // Finishing overlay
            if vm.state == .finishing {
                VStack(spacing: LanditSpacing.md) {
                    ProgressView()
                        .scaleEffect(1.5)
                    Text("Saving recording...")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.5))
            }
        }
        .frame(minHeight: 360)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.lg))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.lg)
                .stroke(Color.landitTextTertiary.opacity(0.3), lineWidth: 1)
        )
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.lg))
    }

    // MARK: - Settings Panel

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.lg) {
            // Mode picker
            VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                Text("Mode")
                    .font(.landitLabel)
                    .foregroundStyle(Color.landitTextSecondary)

                ForEach(VideoRecordingMode.allCases.filter(\.isSupported), id: \.self) { mode in
                    modeButton(mode)
                }
            }

            Divider().opacity(0.3)

            // Title field
            VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                Text("Title (optional)")
                    .font(.landitLabel)
                    .foregroundStyle(Color.landitTextSecondary)

                TextField("Recording title", text: $vm.title)
                    .textFieldStyle(.plain)
                    .padding(LanditSpacing.sm)
                    .background(Color.landitCard)
                    .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
                    .disabled(!vm.isConfigurable)
            }

            Spacer()
        }
        .frame(width: 200)
    }

    private func modeButton(_ mode: VideoRecordingMode) -> some View {
        Button {
            vm.switchMode(to: mode)
        } label: {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: mode.icon)
                    .font(.system(size: 14))
                    .frame(width: 20)
                Text(mode.displayName)
                    .font(.landitBody)
                Spacer()
                if vm.selectedMode == mode {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.landitGreen)
                }
            }
            .padding(LanditSpacing.sm)
            .background(vm.selectedMode == mode ? Color.landitGreen.opacity(0.1) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .disabled(!vm.isConfigurable)
        .opacity(vm.isConfigurable ? 1 : 0.5)
    }

    // MARK: - Mic Level

    private var micLevelBar: some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: "mic.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.landitBlue)
            ProgressView(value: Double(vm.audioEngine.audioLevel), total: 1.0)
                .tint(Color.landitBlue)
                .frame(maxWidth: .infinity)
            Text("Mic Level")
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextTertiary)
        }
        .padding(LanditSpacing.md)
        .landitCard()
    }

    // MARK: - Control Bar

    private var controlBar: some View {
        HStack(spacing: LanditSpacing.lg) {
            Spacer()

            switch vm.state {
            case .idle, .error:
                Button {
                    vm.startRecording()
                } label: {
                    HStack(spacing: LanditSpacing.sm) {
                        Circle()
                            .fill(Color.landitRed)
                            .frame(width: 12, height: 12)
                        Text("Record")
                            .font(.landitBody)
                    }
                }
                .buttonStyle(LanditPrimaryButtonStyle())

            case .countdown:
                Button {
                    Task { await vm.stopRecording() }
                } label: {
                    Text("Cancel")
                        .font(.landitBody)
                }
                .buttonStyle(LanditSecondaryButtonStyle())

            case .recording:
                Button {
                    vm.pauseRecording()
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "pause.fill")
                        Text("Pause")
                    }
                    .font(.landitBody)
                }
                .buttonStyle(LanditSecondaryButtonStyle())

                Button {
                    Task { await vm.stopRecording() }
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "stop.fill")
                        Text("Stop")
                    }
                    .font(.landitBody)
                }
                .buttonStyle(LanditPrimaryButtonStyle())

            case .paused:
                Button {
                    vm.resumeRecording()
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "play.fill")
                        Text("Resume")
                    }
                    .font(.landitBody)
                }
                .buttonStyle(LanditSecondaryButtonStyle())

                Button {
                    Task { await vm.stopRecording() }
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "stop.fill")
                        Text("Stop")
                    }
                    .font(.landitBody)
                }
                .buttonStyle(LanditPrimaryButtonStyle())

            case .finishing:
                ProgressView()
                    .scaleEffect(0.8)
                Text("Saving...")
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextSecondary)
            }

            Spacer()
        }
        .padding(LanditSpacing.md)
        .landitCard()
    }

    // MARK: - Countdown Overlay

    private var countdownOverlay: some View {
        Text("\(vm.countdownValue)")
            .font(.system(size: 120, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.4))
            .id(vm.countdownValue) // force view identity change for animation
            .transition(.scale.combined(with: .opacity))
            .animation(.easeOut(duration: 0.3), value: vm.countdownValue)
    }

    // MARK: - Recording Indicator

    private var recordingIndicator: some View {
        HStack(spacing: LanditSpacing.sm) {
            recordingDot
            Text("REC")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.landitRed)
            Text(vm.elapsedTimeFormatted)
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.landitTextSecondary)
        }
    }

    private var recordingBadge: some View {
        HStack(spacing: LanditSpacing.xs) {
            recordingDot
            Text(vm.elapsedTimeFormatted)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, LanditSpacing.sm)
        .padding(.vertical, LanditSpacing.xs)
        .background(.black.opacity(0.6))
        .clipShape(Capsule())
    }

    private var recordingDot: some View {
        Circle()
            .fill(Color.landitRed)
            .frame(width: 8, height: 8)
            .modifier(PulsingModifier())
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.landitRed)
            Text(message)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
            Button("Dismiss") {
                vm.errorMessage = nil
                if vm.state == .error { vm.state = .idle }
            }
            .buttonStyle(LanditGhostButtonStyle())
        }
        .padding(LanditSpacing.md)
        .background(Color.landitRed.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
    }
}

// MARK: - Pulsing Animation

private struct PulsingModifier: ViewModifier {
    @State private var isPulsing = false

    func body(content: Content) -> some View {
        content
            .opacity(isPulsing ? 0.3 : 1.0)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    isPulsing = true
                }
            }
    }
}
