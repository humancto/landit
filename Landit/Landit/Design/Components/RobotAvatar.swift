import SwiftUI

/// Friendly robot face — used as the mascot for the AI Providers section.
///
/// Drawn entirely in SwiftUI shapes so it scales cleanly, adapts to any tint,
/// and doesn't require shipping a raster or SVG asset. Style takes cues from
/// the GitHub Octocat / Hugging Face vibe: rounded head, glowing eyes, small
/// antenna, subtle gradient background.
struct RobotAvatar: View {
    var size: CGFloat = 56
    /// Primary gradient colors — head fill + background glow.
    var tintStart: Color = .landitBlue
    var tintEnd: Color = .landitPurple

    var body: some View {
        ZStack {
            // Soft gradient backdrop
            RoundedRectangle(cornerRadius: size * 0.24)
                .fill(
                    LinearGradient(
                        colors: [tintStart.opacity(0.22), tintEnd.opacity(0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24)
                        .stroke(
                            LinearGradient(
                                colors: [tintStart.opacity(0.45), tintEnd.opacity(0.45)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )

            robot
                .frame(width: size * 0.72, height: size * 0.72)
        }
        .frame(width: size, height: size)
    }

    private var robot: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Antenna stalk
                Rectangle()
                    .fill(Color.landitTextSecondary)
                    .frame(width: w * 0.04, height: h * 0.12)
                    .offset(y: -h * 0.44)

                // Antenna bulb
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [tintStart, tintEnd],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w * 0.14, height: w * 0.14)
                    .shadow(color: tintStart.opacity(0.9), radius: 4)
                    .offset(y: -h * 0.52)

                // Head — rounded square with gradient
                RoundedRectangle(cornerRadius: w * 0.22)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.95),
                                Color.white.opacity(0.82),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: w * 0.82, height: h * 0.78)
                    .overlay(
                        RoundedRectangle(cornerRadius: w * 0.22)
                            .stroke(Color.black.opacity(0.15), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(0.25), radius: 3, y: 1)

                // Ear bolts
                Group {
                    RoundedRectangle(cornerRadius: w * 0.02)
                        .fill(Color.landitTextSecondary.opacity(0.7))
                        .frame(width: w * 0.06, height: h * 0.16)
                        .offset(x: -w * 0.44)
                    RoundedRectangle(cornerRadius: w * 0.02)
                        .fill(Color.landitTextSecondary.opacity(0.7))
                        .frame(width: w * 0.06, height: h * 0.16)
                        .offset(x: w * 0.44)
                }

                // Visor — dark band with glowing eyes
                RoundedRectangle(cornerRadius: w * 0.08)
                    .fill(
                        LinearGradient(
                            colors: [Color.black.opacity(0.9), Color.black.opacity(0.7)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w * 0.6, height: h * 0.28)
                    .offset(y: -h * 0.05)

                // Eyes — glowing dots
                HStack(spacing: w * 0.14) {
                    Circle()
                        .fill(tintStart)
                        .frame(width: w * 0.1, height: w * 0.1)
                        .shadow(color: tintStart, radius: 3)
                    Circle()
                        .fill(tintEnd)
                        .frame(width: w * 0.1, height: w * 0.1)
                        .shadow(color: tintEnd, radius: 3)
                }
                .offset(y: -h * 0.05)

                // Mouth — tiny smile line
                RoundedRectangle(cornerRadius: w * 0.01)
                    .fill(Color.landitTextSecondary.opacity(0.6))
                    .frame(width: w * 0.22, height: h * 0.025)
                    .offset(y: h * 0.22)
            }
            .frame(width: w, height: h)
        }
    }
}

#Preview {
    HStack(spacing: 16) {
        RobotAvatar(size: 44)
        RobotAvatar(size: 56)
        RobotAvatar(size: 80, tintStart: .landitGreen, tintEnd: .landitBlue)
    }
    .padding()
    .background(Color.black)
}
