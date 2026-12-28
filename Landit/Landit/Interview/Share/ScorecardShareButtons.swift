import AppKit
import SwiftUI
import os.log

/// Preview of the share card plus Copy image / Save PNG / Share, for a finished session.
/// Renders nothing for sessions without a real score (placeholder or fallback feedback).
struct ScorecardShareButtons: View {
    let session: InterviewSession

    @AppStorage("scorecard.hideRole") private var hideRole = true
    @State private var roleLabel: String?
    @State private var rendered: Rendered?
    @State private var shareAnchor = ShareCardAnchorBox()

    private static let logger = Logger(subsystem: "com.landit.app", category: "ScorecardShare")
    private static let aspectRatio = ScorecardCardView.size.width / ScorecardCardView.size.height

    private struct Rendered {
        let model: ScorecardCardModel
        let png: Data
        let image: NSImage
    }

    private var model: ScorecardCardModel {
        .make(session: session, roleLabel: roleLabel, hideRole: hideRole)
    }

    static let sampleCaption = "Sample sessions can't be shared."

    var body: some View {
        if SampleData.isSampleSessionID(session.id) {
            sampleDisabledRow
        } else if ScorecardCardModel.isShareable(session) {
            content
                .task(id: session.id) {
                    roleLabel = nil
                    roleLabel = await Self.resolveRoleLabel(for: session)
                }
                .task(id: model) {
                    await renderPreview(for: model)
                }
        }
    }

    // MARK: Layout

    private var sampleDisabledRow: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Button {} label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .disabled(true)
            .accessibilityLabel("Share scorecard image")
            Text(Self.sampleCaption)
                .font(.landitCaption)
                .foregroundStyle(Color.landitTextTertiary)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            preview

            Toggle("Hide role and notes", isOn: $hideRole)
                .toggleStyle(.checkbox)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextSecondary)
                .help(roleLabel == nil
                      ? "No role linked to this session; hides AI-written notes"
                      : "Keeps the role, company and AI-written notes off the image")

            ViewThatFits(in: .horizontal) {
                buttonRow(iconOnly: false)
                buttonRow(iconOnly: true)
            }
        }
    }

    private var preview: some View {
        ZStack {
            Color.landitCard
            if let rendered {
                Image(nsImage: rendered.image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(Self.aspectRatio, contentMode: .fit)
                    .accessibilityLabel("Scorecard image preview")
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .aspectRatio(Self.aspectRatio, contentMode: .fit)
        .frame(maxWidth: 360)
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
    }

    private func buttonRow(iconOnly: Bool) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Button(action: copyImage) {
                buttonLabel("Copy image", systemImage: "doc.on.doc", iconOnly: iconOnly)
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .accessibilityLabel("Copy scorecard image")
            .help("Copy scorecard image (Shift-Command-C)")

            Button(action: saveImage) {
                buttonLabel("Save PNG", systemImage: "square.and.arrow.down", iconOnly: iconOnly)
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .accessibilityLabel("Save scorecard image")
            .help("Save the scorecard as a PNG file")

            Button(action: shareImage) {
                buttonLabel("Share", systemImage: "square.and.arrow.up", iconOnly: iconOnly)
                    .background(ShareCardPickerAnchor(box: shareAnchor))
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .accessibilityLabel("Share scorecard image")
            .help("Share the scorecard image")
        }
    }

    @ViewBuilder
    private func buttonLabel(_ title: String, systemImage: String, iconOnly: Bool) -> some View {
        if iconOnly {
            Label(title, systemImage: systemImage).labelStyle(.iconOnly)
        } else {
            Label(title, systemImage: systemImage)
        }
    }

    // MARK: Rendering

    private func renderPreview(for key: ScorecardCardModel) async {
        rendered = nil
        do {
            let png = try ScorecardImageExporter.renderPNG(model: key)
            guard let image = NSImage(data: png) else { throw ScorecardExportError.encodeFailed }
            rendered = Rendered(model: key, png: png, image: image)
        } catch {
            Self.logger.error("Scorecard preview render failed: code \((error as NSError).code)")
            ToastManager.shared.show("Couldn't create scorecard image", style: .error)
        }
    }

    /// The cached PNG when it matches the current model, otherwise a fresh render,
    /// so an export always matches what the card would show right now.
    private func currentPNG() -> (model: ScorecardCardModel, png: Data)? {
        let current = model
        if let rendered, rendered.model == current { return (current, rendered.png) }
        do {
            return (current, try ScorecardImageExporter.renderPNG(model: current))
        } catch {
            Self.logger.error("Scorecard render failed: code \((error as NSError).code)")
            ToastManager.shared.show("Couldn't create scorecard image", style: .error)
            return nil
        }
    }

    // MARK: Actions

    private func copyImage() {
        guard let (_, png) = currentPNG() else { return }
        if ScorecardImageExporter.copy(png) {
            ToastManager.shared.show("Scorecard copied", style: .success)
        } else {
            ToastManager.shared.show("Couldn't copy the scorecard image", style: .error)
        }
    }

    private func saveImage() {
        guard let (model, png) = currentPNG() else { return }
        ScorecardImageExporter.save(
            png,
            suggestedName: ScorecardImageExporter.suggestedFileName(for: model),
            window: shareAnchor.view?.window
        )
    }

    private func shareImage() {
        guard let (model, png) = currentPNG() else { return }
        let shown = ShareCardRenderer.presentPicker(
            png,
            suggestedName: ScorecardImageExporter.suggestedFileName(for: model),
            root: ScorecardImageExporter.defaultShareRoot,
            anchor: shareAnchor.view
        )
        if !shown {
            ToastManager.shared.show("Couldn't open the share menu", style: .error)
        }
    }

    // MARK: Role

    /// "Title · Company" from the linked application, or nil. No profile fallback:
    /// the profile's target role is not the role this interview was for.
    private static func resolveRoleLabel(for session: InterviewSession) async -> String? {
        guard let applicationId = session.applicationId, !applicationId.isEmpty else { return nil }
        do {
            guard let app = try await ApplicationStore.shared.fetch(id: applicationId) else { return nil }
            let parts = [app.title, app.company]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        } catch {
            logger.debug("Scorecard role lookup failed: code \((error as NSError).code)")
            return nil
        }
    }
}

// MARK: - Previews

#if DEBUG
#Preview("History pane, minimum width") {
    ScorecardShareButtons(session: ScorecardPreviewFixtures.session())
        .frame(width: 400 - 2 * LanditSpacing.xl)
        .padding()
}

#Preview("Narrow (icon-only)") {
    ScorecardShareButtons(session: ScorecardPreviewFixtures.session())
        .frame(width: 240)
        .padding()
}

#Preview("Fallback session (renders nothing)") {
    ScorecardShareButtons(session: ScorecardPreviewFixtures.session(
        score: 50,
        categories: """
        [{"category":"Technical","score":50,"feedback":"Could not generate detailed feedback."}]
        """,
        strengths: #"["Completed the interview"]"#,
        weaknesses: "[]"
    ))
    .frame(width: 352, height: 100)
    .padding()
}
#endif
