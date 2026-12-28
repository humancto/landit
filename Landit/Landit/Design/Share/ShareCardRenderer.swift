import AppKit
import SwiftUI
import UniformTypeIdentifiers
import os.log

enum ShareCardError: Error, Equatable {
    case renderFailed
    case encodeFailed
}

/// Fixed sRGB palette shared by the 1200x630 share cards. Not the dynamic Theme
/// semantics, so an image is identical in light mode, dark mode and headless tests.
enum ShareCardPalette {
    static let bg = Color(hex: "1C1C1E")
    static let panel = Color(hex: "2C2C2E")
    static let textPrimary = Color(hex: "F5F5F7")
    static let textSecondary = Color(hex: "A1A1A6")
    static let textTertiary = Color(hex: "6E6E73")
    static let border = Color(hex: "3A3A3C")
}

/// Shared render + Copy / Save / Share pipeline for social share cards.
///
/// Renders any SwiftUI view to a PNG at 2x and hands it to the pasteboard, a save
/// panel or a temp file for NSSharingServicePicker. Runs on the main actor because
/// `ImageRenderer` and AppKit panels require it.
@MainActor
enum ShareCardRenderer {
    /// Open Graph card size in points. The rendered PNG is 2400x1260 px.
    nonisolated static let pointSize = CGSize(width: 1200, height: 630)
    nonisolated static let scale: CGFloat = 2

    private static let logger = Logger(subsystem: "com.landit.app", category: "ShareCard")

    // MARK: Render

    /// PNG of `view` at 2x. The view should fix its own frame to `pointSize`.
    static func renderPNG(_ view: some View) throws -> Data {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(pointSize)
        renderer.isOpaque = true

        guard let cgImage = renderer.cgImage else {
            throw ShareCardError.renderFailed
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = pointSize
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw ShareCardError.encodeFailed
        }
        return png
    }

    /// File-name safe version of a date stamp ("/" and ":" become "-").
    nonisolated static func fileSafe(_ stamp: String) -> String {
        stamp
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
    }

    // MARK: Copy

    /// Writes one pasteboard item carrying PNG and TIFF, so both modern apps and
    /// TIFF-only targets can paste it. Returns whether the write succeeded.
    @discardableResult
    static func copy(_ png: Data, to pasteboard: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png) else { return false }
        if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    // MARK: Save

    /// User-facing strings for the save panel and its result toasts.
    struct SaveText {
        let panelTitle: String
        let savedToast: String
        let failedToast: String
    }

    /// Shows a save panel (as a sheet on `window` when given) and writes the PNG.
    /// The app is not sandboxed, so no entitlements are involved.
    static func save(_ png: Data, suggestedName: String, window: NSWindow?, text: SaveText) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.title = text.panelTitle

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try png.write(to: url, options: .atomic)
                ToastManager.shared.show(text.savedToast, style: .success)
            } catch {
                logger.error("Share card save failed: code \((error as NSError).code)")
                ToastManager.shared.show(text.failedToast, style: .error)
            }
        }

        if let window {
            panel.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { finish(response) }
            }
        } else {
            finish(panel.runModal())
        }
    }

    // MARK: Share file

    static let shareFileMaxAge: TimeInterval = 60 * 60

    /// Writes the PNG to `root/<UUID>/<suggestedName>` for NSSharingServicePicker.
    /// Each share gets its own directory so a new share never overwrites a file an
    /// in-flight AirDrop or Mail compose is still reading. Directories older than
    /// an hour are pruned first (best effort).
    static func writeShareFile(
        _ png: Data,
        suggestedName: String,
        root: URL,
        now: Date = .now
    ) throws -> URL {
        let fm = FileManager.default
        pruneShareDirectories(in: root, now: now)

        let dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(suggestedName)
        try png.write(to: url, options: .atomic)
        return url
    }

    /// Writes the share file and shows NSSharingServicePicker anchored to `anchor`.
    /// Returns false (after logging) when the anchor is not in a window or the file
    /// could not be written; callers show their own toast.
    @discardableResult
    static func presentPicker(_ png: Data, suggestedName: String, root: URL, anchor: NSView?) -> Bool {
        guard let anchor, anchor.window != nil else {
            logger.error("Share card picker has no anchor in a window")
            return false
        }
        do {
            let url = try writeShareFile(png, suggestedName: suggestedName, root: root)
            let picker = NSSharingServicePicker(items: [url])
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            return true
        } catch {
            logger.error("Share card file failed: code \((error as NSError).code)")
            return false
        }
    }

    private static func pruneShareDirectories(in root: URL, now: Date) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return }
        do {
            let children = try fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey]
            )
            for child in children {
                do {
                    let values = try child.resourceValues(forKeys: [.creationDateKey, .isDirectoryKey])
                    guard values.isDirectory == true, let created = values.creationDate,
                          now.timeIntervalSince(created) > shareFileMaxAge else { continue }
                    try fm.removeItem(at: child)
                } catch {
                    logger.debug("Share card prune skipped an item: code \((error as NSError).code)")
                }
            }
        } catch {
            logger.debug("Share card prune failed: code \((error as NSError).code)")
        }
    }
}

// MARK: - Share anchor

/// Holds the NSViews behind a Share button so the action can anchor
/// NSSharingServicePicker to it. Writing here is not a SwiftUI state mutation.
/// Several views can be registered (ViewThatFits may build both branches);
/// `view` returns the one that is actually in a window.
@MainActor
final class ShareCardAnchorBox {
    private let views = NSHashTable<NSView>.weakObjects()

    func register(_ view: NSView) { views.add(view) }

    var view: NSView? {
        views.allObjects.first { $0.window != nil } ?? views.allObjects.first
    }
}

/// Put in a Share button label's `.background` to register its NSView with `box`.
struct ShareCardPickerAnchor: NSViewRepresentable {
    let box: ShareCardAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.register(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.register(nsView)
    }
}
