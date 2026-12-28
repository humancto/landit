import AppKit
import SwiftUI
import Testing
@testable import Landit

@MainActor
@Suite("Share card renderer", .serialized)
struct ShareCardRendererTests {
    private struct FixedCard: View {
        var body: some View {
            ShareCardPalette.bg
                .frame(width: ShareCardRenderer.pointSize.width, height: ShareCardRenderer.pointSize.height)
        }
    }

    @Test func rendersAnyViewToPNGAt2400x1260() throws {
        let png = try ShareCardRenderer.renderPNG(FixedCard())
        #expect(Array(png.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.pixelsWide == 2400)
        #expect(rep.pixelsHigh == 1260)
    }

    @Test func fileSafeStampReplacesSeparators() {
        #expect(ShareCardRenderer.fileSafe("2026/10/11 18:30") == "2026-10-11 18-30")
    }
}
