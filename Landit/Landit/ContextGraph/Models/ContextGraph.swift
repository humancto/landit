import Foundation

struct ContextGraph: Sendable {
    var nodes: [GraphNode]
    var edges: [GraphEdge]

    /// O(1) lookup from node ID to array index
    private var nodeIndex: [String: Int]

    init(nodes: [GraphNode], edges: [GraphEdge]) {
        // Case variants of the same role can generate identical IDs.
        var seen = Set<String>()
        self.nodes = nodes.filter { seen.insert($0.id).inserted }
        seen.removeAll(keepingCapacity: true)
        self.edges = edges.filter { seen.insert($0.id).inserted }
        self.nodeIndex = Dictionary(uniqueKeysWithValues: self.nodes.enumerated().map { ($1.id, $0) })
    }

    func node(id: String) -> GraphNode? {
        guard let idx = nodeIndex[id] else { return nil }
        return nodes[idx]
    }

    func neighbors(of nodeId: String) -> [GraphNode] {
        let connectedIds = edges.compactMap { edge -> String? in
            if edge.sourceId == nodeId { return edge.targetId }
            if edge.targetId == nodeId { return edge.sourceId }
            return nil
        }
        return connectedIds.compactMap { node(id: $0) }
    }

    func edges(for nodeId: String) -> [GraphEdge] {
        edges.filter { $0.sourceId == nodeId || $0.targetId == nodeId }
    }

    var nodeCount: Int { nodes.count }
    var edgeCount: Int { edges.count }
}
