import SwiftUI
import AVKit
import AVFoundation
import CoreMedia

/// NSViewRepresentable wrapping AVPlayerView for native macOS video playback.
struct VideoPlayerNSView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

/// Video player with native controls and custom speed selector.
struct VideoPlayerContainer: View {
    let url: URL
    @Binding var seekTarget: TimeInterval?
    @State private var player: AVPlayer
    @State private var selectedSpeed: Float = 1.0

    private let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    init(url: URL, seekTarget: Binding<TimeInterval?> = .constant(nil)) {
        self.url = url
        self._seekTarget = seekTarget
        self._player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VStack(spacing: LanditSpacing.sm) {
            VideoPlayerNSView(player: player)
                .frame(maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))

            // Speed controls
            HStack(spacing: LanditSpacing.xs) {
                Image(systemName: "speedometer")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
                ForEach(speeds, id: \.self) { speed in
                    Button {
                        selectedSpeed = speed
                        applySpeed(speed)
                    } label: {
                        Text(speedLabel(speed))
                            .font(.system(size: 11, weight: selectedSpeed == speed ? .bold : .regular))
                            .foregroundStyle(selectedSpeed == speed ? Color.landitBlue : Color.landitTextSecondary)
                            .padding(.horizontal, LanditSpacing.xs)
                            .padding(.vertical, 2)
                            .background(selectedSpeed == speed ? Color.landitBlue.opacity(0.1) : Color.clear)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }
        }
        .onDisappear {
            player.pause()
        }
        .onChange(of: url) {
            player.pause()
            player = AVPlayer(url: url)
            selectedSpeed = 1.0
        }
        .onChange(of: seekTarget) {
            guard let target = seekTarget else { return }
            let time = CMTime(seconds: target, preferredTimescale: 600)
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            if player.rate == 0 {
                player.play()
                player.rate = selectedSpeed
            }
            seekTarget = nil
        }
    }

    private func applySpeed(_ speed: Float) {
        // Only apply rate if currently playing (rate > 0)
        if player.rate > 0 {
            player.rate = speed
        }
        // Also set defaultRate for when play resumes
        player.defaultRate = speed
    }

    private func speedLabel(_ speed: Float) -> String {
        if speed == Float(Int(speed)) {
            return "\(Int(speed))x"
        }
        return String(format: "%.1fx", speed)
    }
}
