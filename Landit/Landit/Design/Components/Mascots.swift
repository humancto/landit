import SwiftUI

// MARK: - Dragon Mascot

/// A friendly dragon drawn in SwiftUI shapes. Used for empty states where
/// something is waiting to be unlocked or created — "no data yet" vibes.
struct DragonMascot: View {
    var size: CGFloat = 120
    var accent: Color = .landitPurple

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false
    @State private var flameFlicker = false
    @State private var eyesBlink = true

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // Backdrop glow
                Circle()
                    .fill(RadialGradient(
                        colors: [accent.opacity(0.15), Color.clear],
                        center: .center, startRadius: 0, endRadius: w * 0.55
                    ))

                // Body
                dragonBody(w: w, h: h)
                    .scaleEffect(breathe ? 1.03 : 0.97)

                // Wings
                wing(w: w, h: h, flip: false)
                    .offset(x: -w * 0.28, y: -h * 0.08)
                    .rotationEffect(.degrees(breathe ? -5 : 5), anchor: .bottomTrailing)
                wing(w: w, h: h, flip: true)
                    .offset(x: w * 0.28, y: -h * 0.08)
                    .rotationEffect(.degrees(breathe ? 5 : -5), anchor: .bottomLeading)

                // Head
                dragonHead(w: w, h: h)

                // Small flame puff
                if flameFlicker {
                    flamePuff(w: w, h: h)
                }

                // Tail
                dragonTail(w: w, h: h)
            }
            .frame(width: w, height: h)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                breathe = true
            }
            Task { @MainActor in
                while true {
                    try? await Task.sleep(for: .seconds(Double.random(in: 3.0...6.0)))
                    withAnimation(.easeInOut(duration: 0.3)) { flameFlicker = true }
                    try? await Task.sleep(for: .seconds(0.8))
                    withAnimation(.easeInOut(duration: 0.3)) { flameFlicker = false }
                    // Blink
                    try? await Task.sleep(for: .seconds(0.5))
                    withAnimation(.easeInOut(duration: 0.1)) { eyesBlink = false }
                    try? await Task.sleep(for: .milliseconds(150))
                    withAnimation(.easeInOut(duration: 0.1)) { eyesBlink = true }
                }
            }
        }
    }

    private func dragonBody(w: CGFloat, h: CGFloat) -> some View {
        Ellipse()
            .fill(LinearGradient(
                colors: [accent, accent.opacity(0.7)],
                startPoint: .top, endPoint: .bottom
            ))
            .frame(width: w * 0.5, height: h * 0.45)
            .overlay(
                // Belly scales
                Ellipse()
                    .fill(accent.opacity(0.3))
                    .frame(width: w * 0.3, height: h * 0.25)
                    .offset(y: h * 0.04)
            )
            .offset(y: h * 0.1)
    }

    private func wing(w: CGFloat, h: CGFloat, flip: Bool) -> some View {
        WingShape()
            .fill(accent.opacity(0.5))
            .frame(width: w * 0.22, height: h * 0.3)
            .scaleEffect(x: flip ? -1 : 1, y: 1)
    }

    private func dragonHead(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // Head shape
            Ellipse()
                .fill(accent)
                .frame(width: w * 0.3, height: w * 0.25)

            // Horns
            HStack(spacing: w * 0.12) {
                Capsule().fill(accent.opacity(0.8))
                    .frame(width: w * 0.035, height: h * 0.08)
                    .rotationEffect(.degrees(-20))
                Capsule().fill(accent.opacity(0.8))
                    .frame(width: w * 0.035, height: h * 0.08)
                    .rotationEffect(.degrees(20))
            }
            .offset(y: -h * 0.06)

            // Eyes
            HStack(spacing: w * 0.06) {
                dragonEye(size: w * 0.05, open: eyesBlink)
                dragonEye(size: w * 0.05, open: eyesBlink)
            }
            .offset(y: -h * 0.005)

            // Nostrils
            HStack(spacing: w * 0.03) {
                Circle().fill(Color.black.opacity(0.4)).frame(width: 3, height: 3)
                Circle().fill(Color.black.opacity(0.4)).frame(width: 3, height: 3)
            }
            .offset(y: h * 0.03)
        }
        .offset(y: -h * 0.15)
    }

    private func dragonEye(size s: CGFloat, open: Bool) -> some View {
        ZStack {
            if open {
                Ellipse().fill(Color.landitYellow).frame(width: s, height: s * 0.9)
                Ellipse().fill(Color.black).frame(width: s * 0.4, height: s * 0.7)
            } else {
                Capsule().fill(Color.black).frame(width: s * 0.8, height: s * 0.15)
            }
        }
        .frame(width: s, height: s)
    }

    private func flamePuff(w: CGFloat, h: CGFloat) -> some View {
        HStack(spacing: -2) {
            Circle().fill(Color.landitOrange.opacity(0.8)).frame(width: 6, height: 6)
            Circle().fill(Color.landitYellow.opacity(0.7)).frame(width: 5, height: 5)
            Circle().fill(Color.landitRed.opacity(0.5)).frame(width: 4, height: 4)
        }
        .offset(x: w * 0.0, y: -h * 0.06)
    }

    private func dragonTail(w: CGFloat, h: CGFloat) -> some View {
        Capsule()
            .fill(accent.opacity(0.7))
            .frame(width: w * 0.08, height: h * 0.2)
            .rotationEffect(.degrees(30))
            .offset(x: w * 0.2, y: h * 0.3)
    }
}

private struct WingShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.3),
            control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.1)
        )
        p.closeSubpath()
        return p
    }
}

// MARK: - Dog Mascot

/// A playful dog drawn in SwiftUI. Used for empty search results and "fetch"
/// metaphors — "go find some jobs" etc.
struct DogMascot: View {
    var size: CGFloat = 120
    var accent: Color = .landitOrange

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tailWag = false
    @State private var earFlop = false
    @State private var tongue = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Circle()
                    .fill(RadialGradient(
                        colors: [accent.opacity(0.12), Color.clear],
                        center: .center, startRadius: 0, endRadius: w * 0.5
                    ))

                // Tail
                Capsule()
                    .fill(accent.opacity(0.8))
                    .frame(width: w * 0.06, height: h * 0.18)
                    .rotationEffect(.degrees(tailWag ? 25 : -15), anchor: .bottom)
                    .offset(x: w * 0.22, y: -h * 0.02)

                // Body
                Ellipse()
                    .fill(LinearGradient(
                        colors: [accent, accent.opacity(0.75)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .frame(width: w * 0.5, height: h * 0.4)
                    .offset(y: h * 0.1)

                // Belly
                Ellipse()
                    .fill(Color(red: 0.95, green: 0.9, blue: 0.82))
                    .frame(width: w * 0.3, height: h * 0.22)
                    .offset(y: h * 0.14)

                // Head
                dogHead(w: w, h: h)

                // Front paws
                HStack(spacing: w * 0.12) {
                    Capsule().fill(accent.opacity(0.85)).frame(width: w * 0.08, height: h * 0.12)
                    Capsule().fill(accent.opacity(0.85)).frame(width: w * 0.08, height: h * 0.12)
                }
                .offset(y: h * 0.3)
            }
            .frame(width: w, height: h)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.4).repeatForever(autoreverses: true)) {
                tailWag = true
            }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                earFlop = true
            }
            Task { @MainActor in
                while true {
                    try? await Task.sleep(for: .seconds(Double.random(in: 2.5...4.5)))
                    withAnimation(.easeInOut(duration: 0.2)) { tongue.toggle() }
                }
            }
        }
    }

    private func dogHead(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // Head
            Circle()
                .fill(accent)
                .frame(width: w * 0.35, height: w * 0.35)

            // Ears
            Ellipse()
                .fill(accent.opacity(0.7))
                .frame(width: w * 0.12, height: h * 0.14)
                .rotationEffect(.degrees(earFlop ? -30 : -20))
                .offset(x: -w * 0.15, y: -h * 0.04)
            Ellipse()
                .fill(accent.opacity(0.7))
                .frame(width: w * 0.12, height: h * 0.14)
                .rotationEffect(.degrees(earFlop ? 30 : 20))
                .offset(x: w * 0.15, y: -h * 0.04)

            // Snout
            Ellipse()
                .fill(Color(red: 0.95, green: 0.9, blue: 0.82))
                .frame(width: w * 0.18, height: w * 0.12)
                .offset(y: h * 0.025)

            // Eyes
            HStack(spacing: w * 0.07) {
                Circle().fill(Color.black).frame(width: w * 0.04, height: w * 0.04)
                    .overlay(Circle().fill(Color.white).frame(width: w * 0.015).offset(x: -1, y: -1))
                Circle().fill(Color.black).frame(width: w * 0.04, height: w * 0.04)
                    .overlay(Circle().fill(Color.white).frame(width: w * 0.015).offset(x: -1, y: -1))
            }
            .offset(y: -h * 0.01)

            // Nose
            Ellipse()
                .fill(Color.black)
                .frame(width: w * 0.05, height: w * 0.035)
                .offset(y: h * 0.02)

            // Tongue
            if tongue {
                Capsule()
                    .fill(Color.pink)
                    .frame(width: w * 0.04, height: h * 0.06)
                    .offset(y: h * 0.055)
            }
        }
        .offset(y: -h * 0.1)
    }
}

// MARK: - Rocket Mascot

/// A rocket for "launch" / "get started" empty states — onboarding,
/// first-time discovery, etc.
struct RocketMascot: View {
    var size: CGFloat = 120
    var accent: Color = .landitBlue

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false
    @State private var flame = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Circle()
                    .fill(RadialGradient(
                        colors: [accent.opacity(0.12), Color.clear],
                        center: .center, startRadius: 0, endRadius: w * 0.5
                    ))

                VStack(spacing: 0) {
                    // Nose cone
                    Triangle2()
                        .fill(accent)
                        .frame(width: w * 0.18, height: h * 0.12)

                    // Body
                    RoundedRectangle(cornerRadius: w * 0.04)
                        .fill(LinearGradient(
                            colors: [Color.white.opacity(0.95), Color.white.opacity(0.8)],
                            startPoint: .leading, endPoint: .trailing
                        ))
                        .frame(width: w * 0.18, height: h * 0.28)
                        .overlay(
                            Circle()
                                .fill(accent.opacity(0.6))
                                .frame(width: w * 0.08)
                        )

                    // Fins
                    HStack(spacing: w * 0.12) {
                        Fin()
                            .fill(accent.opacity(0.8))
                            .frame(width: w * 0.06, height: h * 0.1)
                        Fin()
                            .fill(accent.opacity(0.8))
                            .frame(width: w * 0.06, height: h * 0.1)
                            .scaleEffect(x: -1)
                    }
                    .offset(y: -h * 0.01)

                    // Flame
                    VStack(spacing: -4) {
                        Ellipse()
                            .fill(Color.landitOrange)
                            .frame(width: w * 0.1, height: h * (flame ? 0.1 : 0.06))
                        Ellipse()
                            .fill(Color.landitYellow.opacity(0.8))
                            .frame(width: w * 0.06, height: h * (flame ? 0.07 : 0.04))
                    }
                }
                .offset(y: hover ? -h * 0.03 : h * 0.03)
            }
            .frame(width: w, height: h)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                hover = true
            }
            withAnimation(.easeInOut(duration: 0.4).repeatForever(autoreverses: true)) {
                flame = true
            }
        }
    }
}

private struct Triangle2: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct Fin: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Cat Mascot

/// A chill cat for "nothing to see here" states — sessions history, analytics
/// with no data, etc.
struct CatMascot: View {
    var size: CGFloat = 120
    var accent: Color = .landitGreen

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var purr = false
    @State private var tailCurl = false
    @State private var eyesSlit = true

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Circle()
                    .fill(RadialGradient(
                        colors: [accent.opacity(0.12), Color.clear],
                        center: .center, startRadius: 0, endRadius: w * 0.5
                    ))

                // Tail
                CurvedTail()
                    .stroke(Color(red: 0.35, green: 0.35, blue: 0.4), style: StrokeStyle(lineWidth: w * 0.06, lineCap: .round))
                    .frame(width: w * 0.3, height: h * 0.2)
                    .rotationEffect(.degrees(tailCurl ? 5 : -5))
                    .offset(x: w * 0.2, y: h * 0.18)

                // Body
                Ellipse()
                    .fill(LinearGradient(
                        colors: [Color(red: 0.4, green: 0.4, blue: 0.45), Color(red: 0.3, green: 0.3, blue: 0.35)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .frame(width: w * 0.45, height: h * 0.35)
                    .scaleEffect(purr ? 1.02 : 0.98)
                    .offset(y: h * 0.12)

                // Head
                catHead(w: w, h: h)

                // Front paws curled under
                HStack(spacing: w * 0.1) {
                    Circle().fill(Color(red: 0.35, green: 0.35, blue: 0.4)).frame(width: w * 0.08)
                    Circle().fill(Color(red: 0.35, green: 0.35, blue: 0.4)).frame(width: w * 0.08)
                }
                .offset(y: h * 0.28)
            }
            .frame(width: w, height: h)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                purr = true
            }
            withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                tailCurl = true
            }
            Task { @MainActor in
                while true {
                    try? await Task.sleep(for: .seconds(Double.random(in: 4.0...7.0)))
                    withAnimation(.easeInOut(duration: 0.15)) { eyesSlit = false }
                    try? await Task.sleep(for: .seconds(2.0))
                    withAnimation(.easeInOut(duration: 0.15)) { eyesSlit = true }
                }
            }
        }
    }

    private func catHead(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // Head
            Circle()
                .fill(Color(red: 0.4, green: 0.4, blue: 0.45))
                .frame(width: w * 0.32)

            // Ears — triangles
            HStack(spacing: w * 0.14) {
                CatEar()
                    .fill(Color(red: 0.4, green: 0.4, blue: 0.45))
                    .frame(width: w * 0.1, height: h * 0.09)
                    .offset(y: -h * 0.005)
                CatEar()
                    .fill(Color(red: 0.4, green: 0.4, blue: 0.45))
                    .frame(width: w * 0.1, height: h * 0.09)
                    .scaleEffect(x: -1)
                    .offset(y: -h * 0.005)
            }
            .offset(y: -h * 0.06)

            // Inner ears
            HStack(spacing: w * 0.16) {
                CatEar()
                    .fill(Color.pink.opacity(0.4))
                    .frame(width: w * 0.05, height: h * 0.04)
                CatEar()
                    .fill(Color.pink.opacity(0.4))
                    .frame(width: w * 0.05, height: h * 0.04)
                    .scaleEffect(x: -1)
            }
            .offset(y: -h * 0.055)

            // Eyes
            HStack(spacing: w * 0.06) {
                catEye(size: w * 0.05, slit: eyesSlit)
                catEye(size: w * 0.05, slit: eyesSlit)
            }
            .offset(y: -h * 0.005)

            // Nose
            Ellipse()
                .fill(Color.pink.opacity(0.6))
                .frame(width: w * 0.03, height: w * 0.02)
                .offset(y: h * 0.015)

            // Whiskers
            Group {
                whisker(w: w).offset(x: -w * 0.12, y: h * 0.02)
                whisker(w: w).offset(x: -w * 0.12, y: h * 0.035).rotationEffect(.degrees(5))
                whisker(w: w).scaleEffect(x: -1).offset(x: w * 0.12, y: h * 0.02)
                whisker(w: w).scaleEffect(x: -1).offset(x: w * 0.12, y: h * 0.035).rotationEffect(.degrees(-5))
            }
        }
        .offset(y: -h * 0.08)
    }

    private func catEye(size s: CGFloat, slit: Bool) -> some View {
        ZStack {
            Ellipse().fill(accent).frame(width: s, height: s * 0.85)
            if slit {
                Ellipse().fill(Color.black).frame(width: s * 0.25, height: s * 0.7)
            } else {
                Capsule().fill(Color.black).frame(width: s * 0.8, height: s * 0.15)
            }
        }
    }

    private func whisker(w: CGFloat) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.4))
            .frame(width: w * 0.1, height: 1)
    }
}

private struct CatEar: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct CurvedTail: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        return p
    }
}

// MARK: - Moon Astronaut Mascot

/// A little astronaut sitting on a crescent moon with twinkling stars.
/// Used for graceful error screens — "something went wrong, but it's okay."
struct MoonAstronautMascot: View {
    var size: CGFloat = 160
    var accent: Color = .landitPurple

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var float = false
    @State private var twinkle = false
    @State private var waveHand = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // Starfield backdrop
                ForEach(0..<12, id: \.self) { i in
                    let angle = Double(i) * 30.0
                    let radius = w * CGFloat.random(in: 0.3...0.48)
                    let starSize = CGFloat.random(in: 2...5)
                    Circle()
                        .fill(Color.white.opacity(twinkle && i % 3 == 0 ? 0.9 : 0.4))
                        .frame(width: starSize, height: starSize)
                        .offset(
                            x: cos(angle * .pi / 180) * radius,
                            y: sin(angle * .pi / 180) * radius
                        )
                }

                // Subtle nebula glow
                Circle()
                    .fill(RadialGradient(
                        colors: [accent.opacity(0.12), Color.clear],
                        center: .center, startRadius: 0, endRadius: w * 0.5
                    ))

                // Crescent moon
                moonShape(w: w, h: h)
                    .offset(y: float ? h * 0.05 : h * 0.08)

                // Astronaut body sitting on moon
                astronautBody(w: w, h: h)
                    .offset(y: float ? -h * 0.02 : h * 0.01)

                // Waving hand
                astronautHand(w: w, h: h)
                    .rotationEffect(.degrees(waveHand ? -15 : 10), anchor: .bottom)
                    .offset(x: w * 0.08, y: float ? -h * 0.12 : -h * 0.09)
            }
            .frame(width: w, height: h)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                float = true
            }
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                twinkle = true
            }
            Task { @MainActor in
                while true {
                    try? await Task.sleep(for: .seconds(Double.random(in: 2.5...5.0)))
                    withAnimation(.easeInOut(duration: 0.6).repeatCount(3, autoreverses: true)) {
                        waveHand = true
                    }
                    try? await Task.sleep(for: .seconds(1.8))
                    waveHand = false
                }
            }
        }
    }

    private func moonShape(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // Moon body
            Circle()
                .fill(LinearGradient(
                    colors: [Color(hue: 0.12, saturation: 0.15, brightness: 0.95), Color(hue: 0.1, saturation: 0.2, brightness: 0.85)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .frame(width: w * 0.45, height: w * 0.45)

            // Crescent shadow
            Circle()
                .fill(Color.landitBg)
                .frame(width: w * 0.38, height: w * 0.38)
                .offset(x: w * 0.1, y: -w * 0.04)

            // Moon craters
            Circle()
                .fill(Color(hue: 0.1, saturation: 0.1, brightness: 0.8).opacity(0.5))
                .frame(width: w * 0.06, height: w * 0.06)
                .offset(x: -w * 0.1, y: w * 0.08)

            Circle()
                .fill(Color(hue: 0.1, saturation: 0.1, brightness: 0.8).opacity(0.4))
                .frame(width: w * 0.04, height: w * 0.04)
                .offset(x: -w * 0.15, y: w * 0.02)
        }
        .offset(y: h * 0.15)
    }

    private func astronautBody(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            // Helmet
            Circle()
                .fill(Color.white)
                .frame(width: w * 0.22, height: w * 0.22)
                .overlay(
                    Circle()
                        .fill(LinearGradient(
                            colors: [accent.opacity(0.6), Color.landitBlue.opacity(0.4)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .frame(width: w * 0.16, height: w * 0.16)
                )
                .offset(y: -h * 0.12)

            // Body (suit)
            RoundedRectangle(cornerRadius: w * 0.06)
                .fill(Color.white.opacity(0.9))
                .frame(width: w * 0.2, height: w * 0.18)

            // Backpack
            RoundedRectangle(cornerRadius: w * 0.03)
                .fill(Color.gray.opacity(0.4))
                .frame(width: w * 0.08, height: w * 0.14)
                .offset(x: -w * 0.12)

            // Legs dangling
            RoundedRectangle(cornerRadius: w * 0.02)
                .fill(Color.white.opacity(0.85))
                .frame(width: w * 0.07, height: w * 0.12)
                .offset(x: -w * 0.04, y: h * 0.12)
                .rotationEffect(.degrees(5))

            RoundedRectangle(cornerRadius: w * 0.02)
                .fill(Color.white.opacity(0.85))
                .frame(width: w * 0.07, height: w * 0.12)
                .offset(x: w * 0.04, y: h * 0.12)
                .rotationEffect(.degrees(-5))

            // Boots
            Ellipse()
                .fill(Color.gray.opacity(0.5))
                .frame(width: w * 0.08, height: w * 0.04)
                .offset(x: -w * 0.05, y: h * 0.17)

            Ellipse()
                .fill(Color.gray.opacity(0.5))
                .frame(width: w * 0.08, height: w * 0.04)
                .offset(x: w * 0.05, y: h * 0.17)
        }
    }

    private func astronautHand(w: CGFloat, h: CGFloat) -> some View {
        // Raised arm waving
        VStack(spacing: 0) {
            Circle()
                .fill(Color.white.opacity(0.9))
                .frame(width: w * 0.06, height: w * 0.06)
            RoundedRectangle(cornerRadius: w * 0.02)
                .fill(Color.white.opacity(0.85))
                .frame(width: w * 0.05, height: w * 0.1)
        }
    }
}

// MARK: - Enhanced Empty State

/// An `EmptyState` variant that uses an illustrated mascot instead of an SF
/// Symbol. Drop-in replacement — same layout, just more personality.
struct IllustratedEmptyState<M: View>: View {
    let mascot: M
    let title: String
    let message: String
    var action: (() -> Void)? = nil
    var actionLabel: String = "Get Started"
    @State private var appeared = false

    var body: some View {
        VStack(spacing: LanditSpacing.lg) {
            mascot
                .frame(width: 120, height: 120)
            VStack(spacing: LanditSpacing.xs) {
                Text(title)
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Text(message)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            if let action {
                Button(actionLabel, action: action)
                    .buttonStyle(LanditPrimaryButtonStyle())
            }
        }
        .padding(LanditSpacing.xxl)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 8)
        .onAppear {
            withAnimation(.easeOut(duration: 0.4).delay(0.1)) {
                appeared = true
            }
        }
    }
}

#Preview("Mascots") {
    HStack(spacing: 40) {
        VStack {
            DragonMascot(size: 150)
            Text("Dragon").font(.caption)
        }
        VStack {
            DogMascot(size: 150)
            Text("Dog").font(.caption)
        }
        VStack {
            RocketMascot(size: 150)
            Text("Rocket").font(.caption)
        }
        VStack {
            CatMascot(size: 150)
            Text("Cat").font(.caption)
        }
        VStack {
            SlothMascot(size: 150)
            Text("Sloth").font(.caption)
        }
        VStack {
            MoonAstronautMascot(size: 150)
            Text("Moon").font(.caption)
        }
    }
    .frame(width: 1050, height: 250)
    .background(Color.landitBg)
}
