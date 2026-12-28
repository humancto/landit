import SwiftUI

/// A delightful loading view shown while AI analysis is running.
/// Features an animated robot character and rotating fun facts.
struct AIAnalyzingView: View {
    let analysisType: String  // "resume", "contract", "linkedin", "cover letter"

    @State private var currentFactIndex = 0
    @State private var factOpacity: Double = 1.0
    @State private var robotBounce: CGFloat = 0
    @State private var scanLineOffset: CGFloat = -100
    @State private var glowPhase: Double = 0
    @State private var dotCount = 0
    @State private var eyeBlink = false
    @State private var sparkleRotation: Double = 0

    private let timer = Timer.publish(every: 4.5, on: .main, in: .common).autoconnect()
    private let dotTimer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: LanditSpacing.xl) {
            Spacer()

            // Animated robot
            ZStack {
                // Glow ring
                Circle()
                    .stroke(
                        AngularGradient(
                            colors: [.landitBlue, .landitGreen, .landitPurple, .landitBlue],
                            center: .center,
                            startAngle: .degrees(glowPhase),
                            endAngle: .degrees(glowPhase + 360)
                        ),
                        lineWidth: 3
                    )
                    .frame(width: 120, height: 120)
                    .blur(radius: 8)

                // Robot face
                ZStack {
                    // Body
                    RoundedRectangle(cornerRadius: 20)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: 0x2A2D35), Color(hex: 0x1E2028)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 80, height: 80)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Color.landitBlue.opacity(0.3), lineWidth: 1)
                        )

                    // Eyes
                    HStack(spacing: 16) {
                        robotEye
                        robotEye
                    }
                    .offset(y: -6)

                    // Mouth — scan line
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.landitGreen)
                        .frame(width: 24, height: 3)
                        .offset(y: 14)
                        .opacity(0.8)

                    // Antenna
                    VStack(spacing: 0) {
                        Circle()
                            .fill(Color.landitGreen)
                            .frame(width: 8, height: 8)
                            .shadow(color: .landitGreen.opacity(0.6), radius: 4)
                        Rectangle()
                            .fill(Color.landitBorder)
                            .frame(width: 2, height: 10)
                    }
                    .offset(y: -48)
                }
                .offset(y: robotBounce)

                // Sparkle particles
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: "sparkle")
                        .font(.system(size: 12))
                        .foregroundStyle(sparkleColor(i))
                        .offset(
                            x: cos(sparkleRotation + Double(i) * 2.094) * 55,
                            y: sin(sparkleRotation + Double(i) * 2.094) * 55
                        )
                        .opacity(0.7)
                }
            }
            .frame(width: 140, height: 140)

            // Status text
            VStack(spacing: LanditSpacing.sm) {
                HStack(spacing: 0) {
                    Text("Analyzing your \(analysisType)")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text(String(repeating: ".", count: dotCount))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                        .frame(width: 24, alignment: .leading)
                }

                // Progress bar
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.landitCard)
                            .frame(height: 6)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(
                                LinearGradient(
                                    colors: [.landitBlue, .landitGreen],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(0, scanLineOffset + 100) / 200 * geo.size.width, height: 6)
                    }
                }
                .frame(width: 200, height: 6)
            }

            // Fun fact card
            VStack(spacing: LanditSpacing.sm) {
                HStack(spacing: LanditSpacing.xs) {
                    Image(systemName: currentFact.icon)
                        .font(.system(size: 12))
                        .foregroundStyle(currentFact.color)
                    Text(currentFact.category)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(currentFact.color)
                }

                Text(currentFact.text)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitTextSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                    .lineSpacing(2)
            }
            .padding(LanditSpacing.lg)
            .background(Color.landitCard.opacity(0.5))
            .cornerRadius(LanditRadius.md)
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(currentFact.color.opacity(0.15), lineWidth: 1)
            )
            .opacity(factOpacity)

            Spacer()
        }
        .padding(LanditSpacing.xl)
        .onAppear {
            currentFactIndex = Int.random(in: 0..<facts.count)
            startAnimations()
        }
        .onReceive(timer) { _ in
            withAnimation(.easeOut(duration: 0.3)) { factOpacity = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                currentFactIndex = (currentFactIndex + 1) % facts.count
                withAnimation(.easeIn(duration: 0.3)) { factOpacity = 1 }
            }
        }
        .onReceive(dotTimer) { _ in
            dotCount = (dotCount + 1) % 4
        }
    }

    private var currentFact: FunFact { facts[currentFactIndex % facts.count] }

    @ViewBuilder
    private var robotEye: some View {
        ZStack {
            Circle()
                .fill(Color.landitBlue)
                .frame(width: 10, height: eyeBlink ? 2 : 10)
                .shadow(color: .landitBlue.opacity(0.5), radius: 3)
            Circle()
                .fill(Color.white.opacity(0.8))
                .frame(width: 3, height: 3)
                .offset(x: 1, y: -1)
                .opacity(eyeBlink ? 0 : 1)
        }
    }

    private func sparkleColor(_ index: Int) -> Color {
        [Color.landitBlue, Color.landitGreen, Color.landitPurple][index % 3]
    }

    private func startAnimations() {
        // Robot bounce
        withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
            robotBounce = -8
        }
        // Glow rotation
        withAnimation(.linear(duration: 3).repeatForever(autoreverses: false)) {
            glowPhase = 360
        }
        // Scan line (progress-like)
        withAnimation(.easeInOut(duration: 8).repeatForever(autoreverses: true)) {
            scanLineOffset = 100
        }
        // Sparkle orbit
        withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) {
            sparkleRotation = .pi * 2
        }
        // Eye blink
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: 2.5...5)))
                withAnimation(.easeInOut(duration: 0.12)) { eyeBlink = true }
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation(.easeInOut(duration: 0.12)) { eyeBlink = false }
            }
        }
    }
}

// MARK: - Fun Facts Data

private struct FunFact {
    let icon: String
    let category: String
    let color: Color
    let text: String
}

private let facts: [FunFact] = [
    // Resume facts
    FunFact(icon: "doc.text", category: "Resume Tip", color: .landitBlue,
            text: "Recruiters spend an average of 7.4 seconds on an initial resume scan. Lead with impact."),
    FunFact(icon: "chart.bar", category: "Did You Know?", color: .landitGreen,
            text: "Resumes with quantified achievements are 40% more likely to get callbacks."),
    FunFact(icon: "text.magnifyingglass", category: "ATS Insight", color: .landitPurple,
            text: "75% of resumes are rejected by ATS before a human ever sees them. Keywords matter."),
    FunFact(icon: "star", category: "Pro Tip", color: .landitYellow,
            text: "The ideal resume length? One page for <10 years experience, two pages for senior roles."),
    FunFact(icon: "bolt", category: "Quick Win", color: .landitOrange,
            text: "Start bullet points with power verbs: Led, Designed, Shipped, Scaled, Optimized."),

    // Interview facts
    FunFact(icon: "mic", category: "Interview Tip", color: .landitBlue,
            text: "The STAR method (Situation, Task, Action, Result) is the gold standard for behavioral questions."),
    FunFact(icon: "person.2", category: "Did You Know?", color: .landitGreen,
            text: "93% of hiring managers say a candidate's attitude during the interview is a deciding factor."),
    FunFact(icon: "clock", category: "Timing", color: .landitPurple,
            text: "Tuesday at 10:30 AM is statistically the best time slot for a job interview."),

    // Job search facts
    FunFact(icon: "globe", category: "Job Market", color: .landitBlue,
            text: "80% of jobs are filled through networking — not job boards. Your connections matter."),
    FunFact(icon: "envelope", category: "Follow-Up", color: .landitGreen,
            text: "Candidates who send a thank-you note within 24 hours are 22% more likely to get hired."),
    FunFact(icon: "briefcase", category: "Career Move", color: .landitPurple,
            text: "The average person changes careers 5-7 times during their working life."),
    FunFact(icon: "dollarsign.circle", category: "Negotiation", color: .landitYellow,
            text: "58% of people never negotiate their salary. Those who do earn an average of $7,500 more."),

    // LinkedIn facts
    FunFact(icon: "link", category: "LinkedIn", color: .landitBlue,
            text: "Profiles with a professional photo get 14x more views. First impressions are visual."),
    FunFact(icon: "text.quote", category: "LinkedIn", color: .landitGreen,
            text: "A strong headline goes beyond your job title. Include what you DO, not just what you ARE."),

    // Contract facts
    FunFact(icon: "shield", category: "Contract Tip", color: .landitPurple,
            text: "Non-compete clauses are unenforceable in California, but common in other states. Know your rights."),
    FunFact(icon: "exclamationmark.triangle", category: "Legal", color: .landitRed,
            text: "Always check the IP assignment clause — some contracts claim ownership of your side projects."),

    // Motivational
    FunFact(icon: "sparkles", category: "You Got This", color: .landitGreen,
            text: "Every expert was once a beginner. Your next role is one great application away."),
    FunFact(icon: "flame", category: "Motivation", color: .landitOrange,
            text: "Rejection isn't failure — it's redirection. The average job search takes 3-6 months."),
    FunFact(icon: "trophy", category: "Fun Fact", color: .landitYellow,
            text: "The word 'salary' comes from the Latin 'salarium' — Roman soldiers were paid in salt."),
    FunFact(icon: "brain", category: "Science", color: .landitPurple,
            text: "The mere exposure effect: applying to a company's posts regularly makes your name feel familiar to recruiters."),
]

// MARK: - Hex color helper (if not already in the project)

private extension Color {
    init(hex: UInt, opacity: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}
