import Foundation

enum ContextGraphExportFormat: Sendable {
    case naturalLanguage
    case json
}

/// Export entry point for the Context Graph view. The on-screen graph may
/// contain sample rows (KIN-18); an export leaves the app, so it always
/// rebuilds the graph without them instead of reusing the rendered one.
struct ContextGraphViewModel: Sendable {
    func exportGraph(
        format: ContextGraphExportFormat,
        builder: ContextGraphBuilder = ContextGraphBuilder()
    ) async throws -> String {
        let graph = try await builder.build(includeSample: false)
        switch format {
        case .naturalLanguage:
            return ContextGraphExporter.naturalLanguage(from: graph)
        case .json:
            return ContextGraphExporter.json(from: graph)
        }
    }
}
