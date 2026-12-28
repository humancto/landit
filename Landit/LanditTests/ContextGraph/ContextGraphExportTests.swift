import Foundation
import Testing
@testable import Landit

@Suite("Context graph export excludes sample data")
struct ContextGraphExportTests {
    @Test(arguments: [ContextGraphExportFormat.naturalLanguage, .json])
    func exportExcludesSampleRows(format: ContextGraphExportFormat) async throws {
        let db = try await SampleFixture.seeded()
        var real = SampleFixture.realApplication()
        real.status = ApplicationStatus.applied.rawValue
        try await ApplicationStore(database: db).insert(real)
        let builder = ContextGraphBuilder(database: db)

        // Positive control: the rendered (on-screen) graph does contain sample rows.
        let rendered = try await builder.build(includeSample: true)
        let renderedText = format == .json
            ? ContextGraphExporter.json(from: rendered)
            : ContextGraphExporter.naturalLanguage(from: rendered)
        #expect(SampleData.allMarkerStrings.contains { renderedText.contains($0) })

        let exported = try await ContextGraphViewModel().exportGraph(format: format, builder: builder)
        // The real application is present: by name in JSON, by count in text.
        #expect(exported.contains(format == .json ? "Realcorp Industries" : "- Companies: 1"))
        for marker in SampleData.allMarkerStrings {
            #expect(!exported.contains(marker), "export leaked \(marker)")
        }
    }
}
