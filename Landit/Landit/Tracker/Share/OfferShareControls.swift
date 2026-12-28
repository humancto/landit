import AppKit
import SwiftUI
import os.log

/// "Reveal companies" toggle plus a Share button that renders the offer-comparison
/// card and opens the system share picker in one click. Copy image / Save PNG sit
/// in a small overflow menu. Renders nothing for fewer than two offers.
///
/// Reveal is deliberately `@State` (not `@AppStorage`): every visit starts anonymised.
struct OfferShareControls: View {
    let offers: [Offer]

    @State private var revealCompanies = false
    @State private var shareAnchor = ShareCardAnchorBox()

    private static let logger = Logger(subsystem: "com.landit.app", category: "OfferShare")

    static let sampleCaption = "Sample offers can't be shared."

    private var hasSampleOffer: Bool { offers.contains { SampleData.isSampleOfferID($0.id) } }

    var body: some View {
        if !OfferComparisonCardModel.isShareable(offers) {
            if hasSampleOffer {
                HStack(spacing: LanditSpacing.sm) {
                    Button {} label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(LanditSecondaryButtonStyle())
                    .disabled(true)
                    .accessibilityLabel("Share offer comparison image")
                    Text(Self.sampleCaption)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
            }
        } else {
            HStack(spacing: LanditSpacing.sm) {
                Toggle("Reveal companies", isOn: $revealCompanies)
                    .toggleStyle(.checkbox)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
                    .help("Off: the image shows Offer A/B/C instead of company names")

                Button(action: share) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .medium))
                        .background(ShareCardPickerAnchor(box: shareAnchor))
                }
                .buttonStyle(LanditSecondaryButtonStyle())
                .accessibilityLabel("Share offer comparison image")
                .help(shareHelp)

                Menu {
                    Button("Copy image", systemImage: "doc.on.doc", action: copy)
                    Button("Save PNG…", systemImage: "square.and.arrow.down", action: save)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More offer comparison image options")
                .help("Copy or save the offer comparison image")
            }
        }
    }

    private var shareHelp: String {
        let real = OfferComparisonCardModel.shareableOffers(offers).count
        let count = min(real, OfferComparisonCardModel.maxOffers)
        let base = "Share the first \(count) offers as an image"
        return real > OfferComparisonCardModel.maxOffers
            ? base + " (the card fits \(OfferComparisonCardModel.maxOffers))"
            : base
    }

    // MARK: Rendering

    private func render() async -> (model: OfferComparisonCardModel, png: Data)? {
        let fallbacks = revealCompanies ? await Self.applicationCompanies(for: offers) : [:]
        guard let model = OfferComparisonCardModel.make(
            offers: offers, revealCompanies: revealCompanies, companyFallbacks: fallbacks
        ) else { return nil }
        do {
            return (model, try OfferComparisonImageExporter.renderPNG(model: model))
        } catch {
            Self.logger.error("Offer card render failed: code \((error as NSError).code)")
            ToastManager.shared.show("Couldn't create the offer comparison image", style: .error)
            return nil
        }
    }

    // MARK: Actions

    private func share() {
        Task {
            guard let (model, png) = await render() else { return }
            let shown = ShareCardRenderer.presentPicker(
                png,
                suggestedName: OfferComparisonImageExporter.suggestedFileName(for: model),
                root: OfferComparisonImageExporter.defaultShareRoot,
                anchor: shareAnchor.view
            )
            if !shown {
                ToastManager.shared.show("Couldn't open the share menu", style: .error)
            }
        }
    }

    private func copy() {
        Task {
            guard let (_, png) = await render() else { return }
            if ShareCardRenderer.copy(png) {
                ToastManager.shared.show("Offer comparison copied", style: .success)
            } else {
                ToastManager.shared.show("Couldn't copy the offer comparison image", style: .error)
            }
        }
    }

    private func save() {
        Task {
            guard let (model, png) = await render() else { return }
            ShareCardRenderer.save(
                png,
                suggestedName: OfferComparisonImageExporter.suggestedFileName(for: model),
                window: shareAnchor.view?.window,
                text: OfferComparisonImageExporter.saveText
            )
        }
    }

    // MARK: Companies

    /// Company names from linked applications, for offers that have none of their own.
    /// Only called when the user has chosen to reveal companies.
    private static func applicationCompanies(for offers: [Offer]) async -> [String: String] {
        var result: [String: String] = [:]
        for offer in OfferComparisonCardModel.shareableOffers(offers).prefix(OfferComparisonCardModel.maxOffers) {
            let own = offer.company?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard own.isEmpty, let applicationId = offer.applicationId, !applicationId.isEmpty else { continue }
            do {
                if let app = try await ApplicationStore.shared.fetch(id: applicationId) {
                    result[offer.id] = app.company
                }
            } catch {
                logger.debug("Offer card company lookup failed: code \((error as NSError).code)")
            }
        }
        return result
    }
}
