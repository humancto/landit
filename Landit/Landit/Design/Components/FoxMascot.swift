import SwiftUI

/// A clever little fox drawn entirely in SwiftUI shapes. Sits at the top of
/// the Salary Insights view — foxes are clever, resourceful, and a bit
/// mischievous, which matches the "look up any salary" vibe.
///
/// No PNG/SVG assets. Scales cleanly. Idles with a breathing scale, a slow
/// head tilt, a wagging tail, and an occasional blink.
struct FoxMascot: View {
    var size: CGFloat = 120
    var accent: Color = .landitOrange

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false
    @State private var tilt = false
    @State private var tailWag = false
    @State private var eyesOpen = true

    // Palette — warm fox oranges with a creamy chest
    private let coatTop = Color(red: 0.96, green: 0.55, blue: 0.20)
    private let coatBottom = Color(red: 0.82, green: 0.38, blue: 0.10)
    private let cream = Color(red: 0.98, green: 0.94, blue: 0.86)
    private let darkPaw = Color(red: 0.30, green: 0.18, blue: 0.10)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // Ambient glow behind the fox
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [accent.opacity(0.22), Color.clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: w * 0.6
                        )
                    )

                // Tail — sits behind the body, wags side-to-side
                tail(w: w, h: h)
                    .offset(x: -w * 0.32, y: h * 0.05)
                    .rotationEffect(.degrees(tailWag ? 14 : -14), anchor: .bottomTrailing)

                // Body group — tilts + breathes
                ZStack {
                    body(w: w, h: h)
                    paws(w: w, h: h)
                    head(w: w, h: h)
                }
                .scaleEffect(breathe ? 1.02 : 0.98)
                .rotationEffect(.degrees(tilt ? 2 : -2), anchor: .bottom)
                .offset(y: h * 0.02)
            }
            .frame(width: w, height: h)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                breathe = true
            }
            withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
                tilt = true
            }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                tailWag = true
            }
            // Blink loop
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

    private func tail(w: CGFloat, h: CGFloat) -> some View {
        // A curved, fluffy tail with a cream tip
        ZStack {
            TailShape()
                .fill(
                    LinearGradient(
                        colors: [coatTop, coatBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: w * 0.38, height: w * 0.22)
            // Cream tip
            Ellipse()
                .fill(cream)
                .frame(width: w * 0.1, height: w * 0.07)
                .offset(x: -w * 0.14, y: -w * 0.06)
        }
    }

    private func body(w: CGFloat, h: CGFloat) -> some View {
        // Rounded chest ellipse with a lighter cream front
        ZStack {
            Ellipse()
                .fill(
                    LinearGradient(
                        colors: [coatTop, coatBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.52, height: h * 0.44)
            // Cream chest
            Ellipse()
                .fill(cream)
                .frame(width: w * 0.28, height: h * 0.30)
                .offset(y: h * 0.03)
        }
        .offset(y: h * 0.18)
    }

    private func paws(w: CGFloat, h: CGFloat) -> some View {
        HStack(spacing: w * 0.08) {
            pawEllipse(w: w)
            pawEllipse(w: w)
        }
        .offset(y: h * 0.36)
    }

    private func pawEllipse(w: CGFloat) -> some View {
        Ellipse()
            .fill(darkPaw)
            .frame(width: w * 0.1, height: w * 0.05)
    }

    private func head(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // Left ear (triangle)
            EarShape()
                .fill(
                    LinearGradient(
                        colors: [coatTop, coatBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.14, height: w * 0.18)
                .overlay(
                    EarShape()
                        .fill(Color(red: 0.25, green: 0.15, blue: 0.08))
                        .frame(width: w * 0.08, height: w * 0.1)
                        .offset(y: w * 0.015)
                )
                .offset(x: -w * 0.15, y: -h * 0.22)
                .rotationEffect(.degrees(-12), anchor: .bottom)

            // Right ear
            EarShape()
                .fill(
                    LinearGradient(
                        colors: [coatTop, coatBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.14, height: w * 0.18)
                .overlay(
                    EarShape()
                        .fill(Color(red: 0.25, green: 0.15, blue: 0.08))
                        .frame(width: w * 0.08, height: w * 0.1)
                        .offset(y: w * 0.015)
                )
                .offset(x: w * 0.15, y: -h * 0.22)
                .rotationEffect(.degrees(12), anchor: .bottom)

            // Face — a rounded triangle-ish shape
            HeadShape()
                .fill(
                    LinearGradient(
                        colors: [coatTop, coatBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: w * 0.44, height: h * 0.36)
                .offset(y: -h * 0.08)

            // Cream snout
            HeadShape()
                .fill(cream)
                .frame(width: w * 0.24, height: h * 0.22)
                .offset(y: -h * 0.02)

            // Eyes
            HStack(spacing: w * 0.09) {
                eye(size: w * 0.06, open: eyesOpen)
                eye(size: w * 0.06, open: eyesOpen)
            }
            .offset(y: -h * 0.11)

            // Nose — small triangle
            NoseShape()
                .fill(Color(red: 0.2, green: 0.1, blue: 0.05))
                .frame(width: w * 0.05, height: w * 0.035)
                .offset(y: h * 0.01)

            // Subtle smile
            FoxSmile()
                .stroke(Color(red: 0.25, green: 0.15, blue: 0.08), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .frame(width: w * 0.08, height: w * 0.03)
                .offset(y: h * 0.05)
        }
    }

    private func eye(size s: CGFloat, open: Bool) -> some View {
        ZStack {
            if open {
                Circle()
                    .fill(Color(red: 0.05, green: 0.05, blue: 0.08))
                    .frame(width: s, height: s)
                Circle()
                    .fill(Color.white)
                    .frame(width: s * 0.25, height: s * 0.25)
                    .offset(x: -s * 0.12, y: -s * 0.12)
            } else {
                Capsule()
                    .fill(Color(red: 0.05, green: 0.05, blue: 0.08))
                    .frame(width: s * 0.9, height: s * 0.18)
            }
        }
        .frame(width: s, height: s)
    }
}

// MARK: Shapes

private struct TailShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY),
            control: CGPoint(x: rect.maxX * 0.1, y: rect.maxY * 0.9)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX * 0.85, y: rect.maxY),
            control: CGPoint(x: rect.maxX * 0.35, y: rect.minY * 1.2 + rect.maxY * 0.3)
        )
        p.closeSubpath()
        return p
    }
}

private struct EarShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY),
            control: CGPoint(x: rect.midX, y: rect.maxY * 1.15)
        )
        p.closeSubpath()
        return p
    }
}

private struct HeadShape: Shape {
    // A rounded, slightly diamond-ish fox face
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.midY),
            control: CGPoint(x: rect.maxX, y: rect.minY * 0.5 + rect.midY * 0.5)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.maxY),
            control: CGPoint(x: rect.maxX * 0.7, y: rect.maxY)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.midY),
            control: CGPoint(x: rect.maxX * 0.3, y: rect.maxY)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY * 0.5 + rect.midY * 0.5)
        )
        p.closeSubpath()
        return p
    }
}

private struct NoseShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

private struct FoxSmile: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.midY),
            control: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.maxY)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.minX + rect.width * 0.75, y: rect.maxY)
        )
        return p
    }
}

#Preview {
    VStack {
        FoxMascot(size: 180)
    }
    .frame(width: 300, height: 300)
    .background(Color.black)
}
