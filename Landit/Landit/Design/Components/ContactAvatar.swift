import SwiftUI

/// Initials are local. Never request a stored or imported thumbnail URL.
struct ContactAvatar: View {
    let name: String
    var size: CGFloat = 40

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first.map(String.init) }
        let joined = letters.joined().uppercased()
        return joined.isEmpty ? "?" : joined
    }

    // Deterministic color pair from name hash — stable across launches.
    private var colorPair: (Color, Color) {
        let palette: [(Color, Color)] = [
            (.landitBlue, .landitPurple),
            (.landitPurple, .landitRed),
            (.landitGreen, .landitBlue),
            (.landitOrange, .landitRed),
            (.landitYellow, .landitOrange),
            (.landitBlue, .landitGreen),
            (.landitPurple, .landitBlue),
            (.landitRed, .landitOrange),
        ]
        // Stable unsigned hash across runs (Swift's hasher seeds each launch).
        var h: UInt64 = 5381
        for byte in name.utf8 { h = ((h << 5) &+ h) &+ UInt64(byte) }
        return palette[Int(h % UInt64(palette.count))]
    }

    var body: some View {
        let (c1, c2) = colorPair
        ZStack {
            // Gradient base (always visible as backing)
            Circle()
                .fill(
                    LinearGradient(
                        colors: [c1, c2],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Initials layer
            Text(initials)
                .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
        }
        .frame(width: size, height: size)
        .overlay(
            Circle()
                .stroke(
                    LinearGradient(
                        colors: [.white.opacity(0.25), .white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: c1.opacity(0.35), radius: 4, y: 1)
    }
}

#Preview {
    HStack(spacing: 16) {
        ContactAvatar(name: "Jane Doe", size: 44)
        ContactAvatar(name: "Alex Rivera", size: 56)
        ContactAvatar(name: "Morgan Lee", size: 72)
        ContactAvatar(name: "Taylor Brooks", size: 96)
    }
    .padding()
    .background(Color.black)
}
