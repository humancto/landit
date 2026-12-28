import SwiftUI

/// Hyperspace launch splash — the screen warps into deep space while the
/// Landit logo sits centered like a rocket blasting through the universe.
/// Star trails streak outward from the center, accelerating into full warp.
struct LaunchSplashView: View {
    private var appState: AppState { AppState.shared }

    @State private var phase: SplashPhase = .idle
    @State private var stars: [WarpStar] = []
    @State private var warpIntensity: Double = 0
    @State private var logoGlow: Double = 0
    @State private var logoScale: Double = 0.5
    @State private var logoOpacity: Double = 0
    @State private var bgBrightness: Double = 0
    @State private var tunnelRotation: Double = 0

    private enum SplashPhase {
        case idle       // dark, stars spawn
        case warpIn     // stars begin streaking outward, logo pulses
        case fullWarp   // maximum warp speed, tunnel effect
        case flash      // white flash + dissolve
    }

    var body: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)

            ZStack {
                // Deep space background
                Color.black
                    .overlay(
                        RadialGradient(
                            colors: [
                                Color(red: 0.02, green: 0.02, blue: 0.08),
                                Color(red: 0.0, green: 0.0, blue: 0.03),
                                .black
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: max(geo.size.width, geo.size.height)
                        )
                    )
                    .opacity(phase == .flash ? 0 : 1)

                // Warp tunnel glow (radial light streaks from center)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.landitBlue.opacity(0.15 * warpIntensity),
                                Color.landitPurple.opacity(0.08 * warpIntensity),
                                .clear
                            ],
                            center: .center,
                            startRadius: 20,
                            endRadius: 300
                        )
                    )
                    .frame(width: 600, height: 600)
                    .rotationEffect(.degrees(tunnelRotation))
                    .scaleEffect(1 + warpIntensity * 0.5)

                // Star field — each star streaks outward from center
                Canvas { context, size in
                    for star in stars {
                        let dx = star.direction.x
                        let dy = star.direction.y
                        let dist = star.distance
                        let streak = star.streakLength * warpIntensity

                        // Current position (from center outward)
                        let x = center.x + dx * dist
                        let y = center.y + dy * dist

                        // Trail start (behind the star toward center)
                        let tx = center.x + dx * max(0, dist - streak)
                        let ty = center.y + dy * max(0, dist - streak)

                        // Skip stars outside bounds
                        guard x > -50, x < size.width + 50,
                              y > -50, y < size.height + 50 else { continue }

                        // Star brightness based on distance (brighter as they fly outward)
                        let brightness = min(1.0, dist / 200.0) * star.brightness

                        // Draw streak line
                        if streak > 2 {
                            var path = Path()
                            path.move(to: CGPoint(x: tx, y: ty))
                            path.addLine(to: CGPoint(x: x, y: y))

                            let lineWidth = star.size * (0.3 + warpIntensity * 0.7)
                            context.stroke(path,
                                           with: .color(star.color.opacity(brightness * 0.7)),
                                           style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        }

                        // Draw star dot
                        let dotSize = star.size * (1 + warpIntensity * 1.5)
                        let rect = CGRect(x: x - dotSize / 2, y: y - dotSize / 2,
                                          width: dotSize, height: dotSize)
                        context.fill(Ellipse().path(in: rect),
                                     with: .color(star.color.opacity(brightness)))
                    }
                }

                // Centered logo — like a ship at the helm
                VStack(spacing: 12) {
                    ZStack {
                        // Engine glow behind logo
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color.landitBlue.opacity(logoGlow * 0.6),
                                        Color.landitPurple.opacity(logoGlow * 0.3),
                                        .clear
                                    ],
                                    center: .center,
                                    startRadius: 10,
                                    endRadius: 80
                                )
                            )
                            .frame(width: 160, height: 160)
                            .blur(radius: 20)

                        // Outer ring pulse
                        Circle()
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.landitBlue.opacity(logoGlow * 0.4),
                                        Color.landitPurple.opacity(logoGlow * 0.2)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 2
                            )
                            .frame(width: 120 + logoGlow * 20, height: 120 + logoGlow * 20)
                            .blur(radius: 3)

                        LanditLogo(size: 80)
                            .shadow(color: Color.landitBlue.opacity(logoGlow * 0.8), radius: 30 * logoGlow)
                    }

                    Text("Landit")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.landitBlue, Color.landitPurple],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .opacity(phase == .idle || phase == .warpIn ? logoOpacity : 0)
                        .blur(radius: phase == .fullWarp ? 4 : 0)
                }
                .scaleEffect(logoScale)
                .opacity(logoOpacity)

                // White flash overlay
                Color.white
                    .opacity(bgBrightness)
                    .ignoresSafeArea()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task {
            await runSequence()
        }
    }

    // MARK: - Animation Sequence

    private func runSequence() async {
        let screenW = NSScreen.main?.frame.width ?? 1440
        let screenH = NSScreen.main?.frame.height ?? 900
        let maxDist = sqrt(screenW * screenW + screenH * screenH) / 2 + 100

        // Spawn initial star field
        spawnStars(count: 200, maxDist: maxDist)

        // Phase 1: Logo fades in (300ms)
        withAnimation(.easeOut(duration: 0.3)) {
            logoOpacity = 1
            logoScale = 1.0
        }
        try? await Task.sleep(for: .milliseconds(350))

        // Phase 2: Warp begins — stars start moving, logo glows (800ms)
        phase = .warpIn
        withAnimation(.easeIn(duration: 0.8)) {
            warpIntensity = 0.4
            logoGlow = 0.6
        }

        // Animate stars outward continuously
        let starTask = Task {
            while !Task.isCancelled {
                updateStars(maxDist: maxDist)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }

        // Slow tunnel rotation
        let rotateTask = Task {
            while !Task.isCancelled {
                withAnimation(.linear(duration: 0.016)) {
                    tunnelRotation += 0.3
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }

        try? await Task.sleep(for: .milliseconds(600))

        // Phase 3: Full warp — maximum speed (600ms)
        phase = .fullWarp
        withAnimation(.easeIn(duration: 0.6)) {
            warpIntensity = 1.0
            logoGlow = 1.0
            logoScale = 0.9
        }

        try? await Task.sleep(for: .milliseconds(700))

        // Phase 4: Smooth dissolve into the app
        phase = .flash
        starTask.cancel()
        rotateTask.cancel()

        // Brief bright flash at the end of warp
        withAnimation(.easeIn(duration: 0.12)) {
            bgBrightness = 0.5
            logoScale = 1.15
            logoGlow = 1.5
        }
        try? await Task.sleep(for: .milliseconds(120))

        // Fade everything out smoothly — the dashboard is visible beneath
        withAnimation(.easeOut(duration: 0.6)) {
            bgBrightness = 0
            logoOpacity = 0
            warpIntensity = 0
        }
        try? await Task.sleep(for: .milliseconds(300))

        // Remove splash with a matched animation so SwiftUI fades it
        withAnimation(.easeOut(duration: 0.3)) {
            appState.showSplash = false
        }
    }

    // MARK: - Star Field

    private func spawnStars(count: Int, maxDist: CGFloat) {
        stars = (0..<count).map { i in
            let angle = Double.random(in: 0...(2 * .pi))
            let dist = CGFloat.random(in: 5...maxDist * 0.7)
            let colors: [Color] = [
                .white,
                Color(red: 0.7, green: 0.8, blue: 1.0),  // cool blue-white
                Color(red: 0.6, green: 0.7, blue: 1.0),  // blue
                Color.landitBlue.opacity(0.9),
                Color.landitPurple.opacity(0.7),
            ]
            return WarpStar(
                id: i,
                direction: CGPoint(x: cos(angle), y: sin(angle)),
                distance: dist,
                speed: CGFloat.random(in: 2...12),
                size: CGFloat.random(in: 1...3),
                streakLength: CGFloat.random(in: 20...120),
                brightness: Double.random(in: 0.3...1.0),
                color: colors.randomElement() ?? .white
            )
        }
    }

    private func updateStars(maxDist: CGFloat) {
        for i in stars.indices {
            let speed = stars[i].speed * (1 + warpIntensity * 8)
            stars[i].distance += speed

            // Respawn stars that fly off screen
            if stars[i].distance > maxDist {
                stars[i].distance = CGFloat.random(in: 2...30)
                let angle = Double.random(in: 0...(2 * .pi))
                stars[i].direction = CGPoint(x: cos(angle), y: sin(angle))
                stars[i].speed = CGFloat.random(in: 2...12)
            }
        }
    }
}

// MARK: - Star Model

private struct WarpStar: Identifiable {
    let id: Int
    var direction: CGPoint   // normalized direction vector from center
    var distance: CGFloat    // distance from center
    var speed: CGFloat       // base speed (multiplied by warp intensity)
    var size: CGFloat
    var streakLength: CGFloat
    var brightness: Double
    var color: Color
}
