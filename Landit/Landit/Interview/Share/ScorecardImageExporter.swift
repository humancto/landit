import AppKit
import SwiftUI

typealias ScorecardExportError = ShareCardError

/// Scorecard-specific wrapper over `ShareCardRenderer`: renders `ScorecardCardView`,
/// names the file, and supplies the scorecard's save-panel and toast strings.
@MainActor
enum ScorecardImageExporter {
    static let pointSize = ScorecardCardView.size
    static let scale: CGFloat = ShareCardRenderer.scale

    // MARK: Render

    /// PNG of the card at 2x: exactly 2400x1260 px.
    static func renderPNG(model: ScorecardCardModel) throws -> Data {
        try ShareCardRenderer.renderPNG(ScorecardCardView(model: model))
    }

    static func suggestedFileName(for model: ScorecardCardModel) -> String {
        "Landit-Scorecard-\(ShareCardRenderer.fileSafe(model.fileDateStamp)).png"
    }

    // MARK: Copy

    @discardableResult
    static func copy(_ png: Data, to pasteboard: NSPasteboard = .general) -> Bool {
        ShareCardRenderer.copy(png, to: pasteboard)
    }

    // MARK: Save

    static func save(_ png: Data, suggestedName: String, window: NSWindow?) {
        ShareCardRenderer.save(png, suggestedName: suggestedName, window: window, text: .init(
            panelTitle: "Save Scorecard",
            savedToast: "Scorecard saved",
            failedToast: "Couldn't save the scorecard image"
        ))
    }

    // MARK: Share file

    nonisolated static var defaultShareRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LanditScorecards", isDirectory: true)
    }

    static var shareFileMaxAge: TimeInterval { ShareCardRenderer.shareFileMaxAge }

    static func writeShareFile(
        _ png: Data,
        suggestedName: String,
        root: URL = defaultShareRoot,
        now: Date = .now
    ) throws -> URL {
        try ShareCardRenderer.writeShareFile(png, suggestedName: suggestedName, root: root, now: now)
    }
}
