import SwiftUI

/// A friendly sloth mascot drawn entirely in SwiftUI shapes.
///
/// Used in places where an empty/waiting state could use a little life — the
/// Cover Letter view's hero, for example. Idles with a gentle breathing
/// scale, a slow sway, and an occasional blink.
///
/// No PNG/SVG assets required. Scales cleanly.
struct SlothMascot: View {
    var size: CGFloat = 120
    var accent: Color = .landitBlue
    var secondary: Color = .landitPurple

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false
    @State private var sway = false
    @State private var blink = false
    @State private var eyesOpen = true

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // Soft backdrop glow
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [accent.opacity(0.18), Color.clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: w * 0.6
                        )
                    )

                // Hanging branch (upper)
                branch(width: w)
                    .offset(y: -h * 0.42)

                // Body group — sways + breathes
                ZStack {
                    body(w: w, h: h)
                    arms(w: w, h: h)
                    face(w: w, h: h)
                }
                .scaleEffect(breathe ? 1.02 : 0.98)
                .rotationEffect(.degrees(sway ? 2.5 : -2.5), anchor: .top)
                .offset(y: h * 0.05)
            }
            .frame(width: w, height: h)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                breathe = true
            }
            withAnimation(.easeInOut(duration: 3.8).repeatForever(autoreverses: true)) {
                sway = true
            }
            // Blink loop — open most of the time, quick closes every 3-5s
            Task { @MainActor in
                while true {
                    try? await Task.sleep(for: .seconds(Double.random(in: 3.0...5.5)))
                    withAnimation(.easeInOut(duration: 0.12)) { eyesOpen = false }
                    try? await Task.sleep(for: .milliseconds(140))
                    withAnimation(.easeInOut(duration: 0.12)) { eyesOpen = true }
                }
            }
        }
    }

    // MARK: Pieces

    private func branch(width w: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: w * 0.02)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.45, green: 0.32, blue: 0.22),
                                 Color(red: 0.30, green: 0.20, blue: 0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.9, height: w * 0.05)
            // A small leaf
            Ellipse()
                .fill(Color.landitGreen.opacity(0.85))
                .frame(width: w * 0.12, height: w * 0.06)
                .rotationEffect(.degrees(-20))
                .offset(x: -w * 0.3, y: -w * 0.02)
            Ellipse()
                .fill(Color.landitGreen.opacity(0.7))
                .frame(width: w * 0.09, height: w * 0.05)
                .rotationEffect(.degrees(15))
                .offset(x: w * 0.28, y: -w * 0.02)
        }
    }

    private func body(w: CGFloat, h: CGFloat) -> some View {
        // Rounded fuzzy body
        Ellipse()
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.72, green: 0.60, blue: 0.48),
                        Color(red: 0.55, green: 0.44, blue: 0.34),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: w * 0.62, height: h * 0.56)
            .overlay(
                // Belly patch
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.88, green: 0.78, blue: 0.65),
                                Color(red: 0.78, green: 0.66, blue: 0.52),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w * 0.42, height: h * 0.38)
                    .offset(y: h * 0.05)
            )
            .offset(y: h * 0.04)
    }

    private func arms(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // Left arm reaching up to branch
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.62, green: 0.50, blue: 0.38),
                            Color(red: 0.48, green: 0.36, blue: 0.26),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.12, height: h * 0.42)
                .rotationEffect(.degrees(25))
                .offset(x: -w * 0.22, y: -h * 0.1)
            // Right arm
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.62, green: 0.50, blue: 0.38),
                            Color(red: 0.48, green: 0.36, blue: 0.26),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.12, height: h * 0.42)
                .rotationEffect(.degrees(-25))
                .offset(x: w * 0.22, y: -h * 0.1)

            // Claws — tiny curved marks at tips of arms
            Group {
                claw().offset(x: -w * 0.32, y: -h * 0.33)
                claw().offset(x: w * 0.32, y: -h * 0.33).scaleEffect(x: -1, y: 1)
            }
        }
    }

    private func claw() -> some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.7)).frame(width: 3, height: 3).offset(x: -3)
            Circle().fill(Color.black.opacity(0.7)).frame(width: 3, height: 3)
            Circle().fill(Color.black.opacity(0.7)).frame(width: 3, height: 3).offset(x: 3)
        }
    }

    private func face(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // Face disk
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.92, green: 0.82, blue: 0.68),
                            Color(red: 0.82, green: 0.70, blue: 0.55),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.42, height: w * 0.42)
                .offset(y: -h * 0.04)

            // Dark "mask" around eyes (classic sloth stripe)
            Ellipse()
                .fill(Color(red: 0.32, green: 0.22, blue: 0.16).opacity(0.9))
                .frame(width: w * 0.36, height: w * 0.14)
                .offset(y: -h * 0.05)

            // Eyes
            HStack(spacing: w * 0.06) {
                eye(size: w * 0.06, open: eyesOpen)
                eye(size: w * 0.06, open: eyesOpen)
            }
            .offset(y: -h * 0.05)

            // Nose
            Triangle()
                .fill(Color(red: 0.25, green: 0.15, blue: 0.08))
                .frame(width: w * 0.04, height: w * 0.03)
                .offset(y: h * 0.0)

            // Smile — a gentle upturn using a bezier
            SmileCurve()
                .stroke(Color(red: 0.25, green: 0.15, blue: 0.08), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .frame(width: w * 0.12, height: w * 0.05)
                .offset(y: h * 0.035)
        }
    }

    private func eye(size s: CGFloat, open: Bool) -> some View {
        ZStack {
            if open {
                Circle()
                    .fill(Color.white)
                    .frame(width: s, height: s)
                Circle()
                    .fill(Color.black)
                    .frame(width: s * 0.6, height: s * 0.6)
                Circle()
                    .fill(Color.white)
                    .frame(width: s * 0.2, height: s * 0.2)
                    .offset(x: -s * 0.1, y: -s * 0.1)
            } else {
                Capsule()
                    .fill(Color.black)
                    .frame(width: s * 0.9, height: s * 0.15)
            }
        }
        .frame(width: s, height: s)
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

private struct SmileCurve: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.midX, y: rect.maxY)
        )
        return p
    }
}

#Preview {
    VStack {
        SlothMascot(size: 180)
    }
    .frame(width: 300, height: 300)
    .background(Color.black)
}
