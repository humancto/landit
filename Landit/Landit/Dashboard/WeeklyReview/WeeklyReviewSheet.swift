import AppKit
import SwiftUI
import os.log

// MARK: - Presenter

/// Holds "the week-in-review sheet should be shown" across navigation and window
/// changes. Opened by the Dashboard button and the Sunday notification; the root
/// sheet coordinator decides when and where it actually appears.
@MainActor @Observable
final class WeeklyReviewPresenter {
    static let shared = WeeklyReviewPresenter()

    private(set) var isPending = false

    init() {}

    func open() { isPending = true }

    func dismiss() { isPending = false }
}

// MARK: - Sheet

/// In-app week-in-review sheet: the card plus Share, Copy, Save PNG and Done.
///
/// The builder call is injected so previews never touch the real database.
struct WeeklyReviewSheet: View {
    enum LoadState {
        case loading
        case loaded(WeeklyReview)
        case failed(String)
    }

    let load: @Sendable () async throws -> WeeklyReview
    let onDone: () -> Void

    @State private var state: LoadState
    @State private var status: String?
    @State private var statusIsError = false
    @State private var statusToken = UUID()
    @State private var shareAnchor = ShareCardAnchorBox()
    private let skipsLoading: Bool

    private static let logger = Logger(subsystem: "com.landit.app", category: "WeeklyReview")
    private static let previewScale: CGFloat = 0.5

    init(
        load: @escaping @Sendable () async throws -> WeeklyReview = {
            try await WeeklyReviewBuilder.build(database: AppDatabase.shared)
        },
        onDone: @escaping () -> Void = { WeeklyReviewPresenter.shared.dismiss() }
    ) {
        self.load = load
        self.onDone = onDone
        self._state = State(initialValue: .loading)
        self.skipsLoading = false
    }

    #if DEBUG
    /// Preview-only: shows `previewState` and never loads.
    init(previewState: LoadState) {
        self.load = { throw CancellationError() }
        self.onDone = {}
        self._state = State(initialValue: previewState)
        self.skipsLoading = true
    }
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.lg) {
            HStack {
                Text("Week in review")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
            }

            content

            HStack(spacing: LanditSpacing.sm) {
                if case .loaded(let review) = state {
                    actions(review)
                }
                if let status {
                    Text(status)
                        .font(.landitCaption)
                        .foregroundStyle(statusIsError ? Color.landitRed : Color.landitGreen)
                        .transition(.opacity)
                }
                Spacer()
                Button("Done", action: onDone)
                    .buttonStyle(LanditPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(LanditSpacing.xl)
        .frame(width: 600 + LanditSpacing.xl * 2)
        .background(Color.landitBg)
        .task {
            guard !skipsLoading else { return }
            await reload()
        }
        // The main window's toast host is covered by the sheet, so host toasts here too.
        .withToasts()
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            ProgressView("Building your week…")
                .frame(width: 600, height: 315)
        case .loaded(let review):
            WeeklyReviewCardView(review: review)
                .scaleEffect(Self.previewScale)
                .frame(width: 600, height: 315)
                .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md, style: .continuous))
                .accessibilityElement(children: .combine)
        case .failed(let message):
            EmptyState(
                icon: "exclamationmark.triangle",
                title: "Couldn't build your week",
                message: message,
                action: { Task { await reload() } },
                actionLabel: "Retry"
            )
            .frame(width: 600, height: 315)
        }
    }

    private func actions(_ review: WeeklyReview) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Button { share(review) } label: {
                Label("Share", systemImage: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .medium))
                    .background(ShareCardPickerAnchor(box: shareAnchor))
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .accessibilityLabel("Share week in review image")

            Button { copy(review) } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(LanditSecondaryButtonStyle())
            .accessibilityLabel("Copy week in review image")

            Menu {
                Button("Save PNG…", systemImage: "square.and.arrow.down") { save(review) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More week in review image options")
        }
    }

    // MARK: Loading

    private func reload() async {
        state = .loading
        do {
            state = .loaded(try await load())
        } catch {
            Self.logger.error("Weekly review build failed: code \((error as NSError).code)")
            state = .failed(error.localizedDescription)
            ToastManager.shared.show("Couldn't build your week in review", style: .error)
        }
    }

    // MARK: Actions

    private func render(_ review: WeeklyReview) -> Data? {
        do {
            return try WeeklyReviewImageExporter.renderPNG(review: review)
        } catch {
            Self.logger.error("Weekly review render failed: code \((error as NSError).code)")
            report("Couldn't create the image", isError: true)
            return nil
        }
    }

    private func share(_ review: WeeklyReview) {
        guard let png = render(review) else { return }
        let shown = ShareCardRenderer.presentPicker(
            png,
            suggestedName: WeeklyReviewImageExporter.suggestedFileName(for: review),
            root: WeeklyReviewImageExporter.defaultShareRoot,
            anchor: shareAnchor.view
        )
        if !shown { report("Couldn't open the share menu", isError: true) }
    }

    private func copy(_ review: WeeklyReview) {
        guard let png = render(review) else { return }
        if ShareCardRenderer.copy(png) {
            report("Copied", isError: false, toast: "Week in review copied")
        } else {
            report("Couldn't copy the image", isError: true)
        }
    }

    private func save(_ review: WeeklyReview) {
        guard let png = render(review) else { return }
        ShareCardRenderer.save(
            png,
            suggestedName: WeeklyReviewImageExporter.suggestedFileName(for: review),
            window: shareAnchor.view?.window,
            text: WeeklyReviewImageExporter.saveText
        )
    }

    /// Inline status for 2 s plus a toast, so feedback never depends on toast placement.
    private func report(_ message: String, isError: Bool, toast: String? = nil) {
        ToastManager.shared.show(toast ?? message, style: isError ? .error : .success)
        let token = UUID()
        statusToken = token
        withAnimation { status = message; statusIsError = isError }
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard statusToken == token else { return }
            withAnimation { status = nil }
        }
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Loading") {
    WeeklyReviewSheet(previewState: .loading)
}

#Preview("Error") {
    WeeklyReviewSheet(previewState: .failed("The database is being restored."))
}

#Preview("Loaded") {
    WeeklyReviewSheet(previewState: .loaded(.previewPopulated))
}

#Preview("Async load") {
    WeeklyReviewSheet(load: { .previewEmpty }, onDone: {})
}
#endif
