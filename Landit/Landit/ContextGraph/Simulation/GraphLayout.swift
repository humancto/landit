import Foundation

/// Fixed spacing leaves room for titles, status and badges. Fit a staggered
/// grid to the actual canvas so opening a graph never requires waiting for it
/// to settle. Neighbors in the input (e.g. a company's contacts) stay together.
struct GraphLayout {
    static let width: CGFloat = 184
    static let height: CGFloat = 132
    let nodes: [GraphNode]
    let scale: CGFloat

    init(nodes: [GraphNode], size: CGSize) {
        guard !nodes.isEmpty, size.width > 0, size.height > 0 else {
            self.nodes = []
            scale = 1
            return
        }
        let count = nodes.count
        let aspect = size.width / size.height
        let cols = min(count, max(1, Int(ceil(sqrt(CGFloat(count) * aspect * Self.height / Self.width)))))
        var rows = (count + cols - 1) / cols
        // Prefer a central row when doing so costs very little zoom.
        let extraRowHeight = CGFloat(rows + 1) * Self.height
        if rows.isMultiple(of: 2), rows < count,
           extraRowHeight * aspect <= CGFloat(cols) * Self.width * 1.05 {
            rows += 1
        }
        scale = min(1.25, size.width / (CGFloat(cols) * Self.width + 12),
                    size.height / (CGFloat(rows) * Self.height + 12))

        var points: [CGPoint] = []
        // Distribute the vacancies symmetrically, starting at the outer rows.
        let missing = rows * cols - count
        for row in 0..<rows {
            let rank = min(2 * row, 2 * (rows - 1 - row) + 1)
            let length = cols - missing / rows - (rank < missing % rows ? 1 : 0)
            let y = (CGFloat(row) - CGFloat(rows - 1) / 2) * Self.height - 20
            for col in 0..<length {
                let x = (CGFloat(col) - CGFloat(length - 1) / 2) * Self.width
                points.append(CGPoint(x: x, y: y))
            }
        }
        let middle = points.indices.min {
            hypot(points[$0].x, points[$0].y) < hypot(points[$1].x, points[$1].y)
        } ?? 0
        var arranged = nodes
        if let user = arranged.firstIndex(where: { $0.type == .user }) {
            arranged.insert(arranged.remove(at: user), at: middle)
        }
        for i in arranged.indices { arranged[i].position = points[i] }
        self.nodes = arranged
    }
}
