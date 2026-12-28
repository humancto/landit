import Foundation
import Testing
import GRDB
@testable import Landit

@Suite("Context graph and sample data")
struct ContextGraphBuilderSampleTests {
    private func seededWithRealApp() async throws -> AppDatabase {
        let db = try await SampleFixture.seeded()
        var real = SampleFixture.realApplication()
        real.status = ApplicationStatus.applied.rawValue
        try await ApplicationStore(database: db).insert(real)
        return db
    }

    private func labels(_ graph: ContextGraph) -> String {
        graph.nodes.map { node in
            ([node.label] + node.metadata.values.sorted()).joined(separator: " ")
        }.joined(separator: "\n")
    }

    @Test func buildIncludingSampleShowsSampleNodes() async throws {
        let db = try await SampleFixture.seeded()
        let graph = try await ContextGraphBuilder(database: db).build(includeSample: true)
        let text = labels(graph)
        #expect(graph.nodes.contains { $0.type == .company && text.contains(SampleData.companyNames[0]) })
        #expect(graph.nodes.contains { $0.type == .contact })
        #expect(graph.nodes.contains { $0.type == .offer })
        #expect(graph.nodes.contains { $0.type == .interview })
        #expect(text.contains(SampleData.contactNames[0]))
    }

    @Test func buildExcludingSampleHasOnlyRealRows() async throws {
        let db = try await seededWithRealApp()
        let graph = try await ContextGraphBuilder(database: db).build(includeSample: false)
        let text = labels(graph)
        for marker in SampleData.allMarkerStrings {
            #expect(!text.contains(marker), "graph leaked \(marker)")
        }
        #expect(!graph.nodes.contains { $0.type == .contact })
        #expect(!graph.nodes.contains { $0.type == .offer })
        #expect(!graph.nodes.contains { $0.type == .interview })
        #expect(!graph.nodes.contains { $0.id == "notes" })
        #expect(graph.nodes.filter { $0.type == .company }.count == 1)
        let pipeline = try #require(graph.node(id: "pipeline"))
        #expect(pipeline.metadata["total"] == "1 jobs tracked")
        #expect(pipeline.metadata["actionable"] == "1 active")

        let ids = Set(graph.nodes.map(\.id))
        for edge in graph.edges {
            #expect(ids.contains(edge.sourceId) && ids.contains(edge.targetId), "dangling edge \(edge.id)")
        }

        let natural = ContextGraphExporter.naturalLanguage(from: graph)
        for marker in SampleData.allMarkerStrings {
            #expect(!natural.contains(marker))
        }
        #expect(natural.contains("- Companies: 1"))
        #expect(!natural.contains("## Offers"))
        #expect(!natural.contains("## Interviews"))
    }

    @Test func referredByEdgeToExcludedContactIsDropped() async throws {
        let db = try await SampleFixture.seeded()
        try await SampleFixture.insert(db, """
            INSERT INTO contacts (id, name, company, referredBy) VALUES ('real-contact', 'Real Person', 'Realcorp', ?)
            """, [SampleData.contactIDs[0]])
        let graph = try await ContextGraphBuilder(database: db).build(includeSample: false)
        let ids = Set(graph.nodes.map(\.id))
        #expect(ids.contains("contact_real-contact"))
        for edge in graph.edges {
            #expect(ids.contains(edge.sourceId) && ids.contains(edge.targetId), "dangling edge \(edge.id)")
        }
    }
}
