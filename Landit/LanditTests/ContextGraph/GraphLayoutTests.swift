import Foundation
import Testing
@testable import Landit

struct GraphLayoutTests {
    @Test func duplicateRoleDoesNotCrashGraph() {
        let role = GraphNode(id: "role_ios", label: "iOS", type: .role, position: .zero, metadata: [:])
        let graph = ContextGraph(nodes: [role, role], edges: [])
        #expect(graph.nodeCount == 1)
        #expect(graph.node(id: role.id)?.label == role.label)
    }

    @Test func labelsHaveSeparateCellsAndFitViewport() {
        for count in [1, 2, 3, 4, 9, 17, 31, 102, 301] {
            for width in [320, 600, 990, 1440] {
                let size = CGSize(width: width, height: 550)
                let nodes = (0..<count).map { i in
                    GraphNode(id: "\(i)", label: "Very long label \(i)", type: i == 0 ? .user : .company,
                              position: .zero, metadata: [:])
                }
                let layout = GraphLayout(nodes: nodes, size: size)
                #expect(layout.nodes.count == count)
                let cells = layout.nodes.map { node in
                    CGRect(x: node.position.x - GraphLayout.width / 2, y: node.position.y - 46,
                           width: GraphLayout.width, height: GraphLayout.height).insetBy(dx: 1, dy: 1)
                }
                let w = size.width / layout.scale
                let h = size.height / layout.scale
                let bounds = CGRect(x: -w/2, y: -h/2, width: w, height: h)
                #expect(cells.allSatisfy { bounds.contains($0) })
                #expect(cells.indices.allSatisfy { i in !cells.prefix(i).contains { $0.intersects(cells[i]) } })
            }
        }
    }
}
