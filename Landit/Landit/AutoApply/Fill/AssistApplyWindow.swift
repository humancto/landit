import SwiftUI
import WebKit
import AppKit
import os

/// Controller + window that hosts the Assist Apply WebView.
///
/// Flow:
/// 1. User clicks "Assist Apply" on a job in the Pipeline/Jobs view.
/// 2. `AssistApplyWindowController.shared.open(url:application:answers:)` is called.
/// 3. A standalone NSWindow opens with a WKWebView that loads the job URL.
/// 4. On `didFinish` the controller detects the ATS, injects the fill script,
///    and shows a toast like "Filled 8 fields — review and Submit".
/// 5. The human reviews the page and clicks the ATS's own Submit button.
/// 6. When the WebView navigates to a thank-you page (heuristic), the
///    controller calls `onApplied` so the pipeline can mark status → applied.
///
/// We deliberately keep state in an NSWindowController instead of a SwiftUI
/// Window because WKWebView needs a real `NSView` lifecycle for cookie/session
/// stability across navigations, and SwiftUI's NSViewRepresentable wrapping
/// loses state on re-renders in macOS 14.
@MainActor
final class AssistApplyWindowController: NSObject {
    static let shared = AssistApplyWindowController()

    private let logger = Logger(subsystem: "com.landit.app", category: "AssistApply")
    private var window: NSWindow?
    private var webView: WKWebView?
    private var navDelegate: AssistApplyNavDelegate?
    private var uiDelegateRef: AssistApplyUIDelegate?

    /// Called when the assist window detects the application was submitted.
    /// The caller (usually PipelineView) uses this to update status → .applied.
    private var onApplied: (() -> Void)?

    /// Current context — which application we're filling for.
    private var currentAppID: String?
    private var currentExecutionID: String?
    private let executionStore = ApplicationExecutionStore(database: AppDatabase.shared)

    /// True while an Assist Apply execution is open and may still write to
    /// the execution ledger. A restore waits for it.
    var hasActiveExecution: Bool { currentExecutionID != nil }

    /// Open the assist window. If a window is already open it navigates to
    /// the new URL instead of opening a second one — users almost never want
    /// multiple assist windows open at once.
    func open(
        url: URL,
        applicationID: String,
        company: String,
        role: String,
        answers: ApplicationAnswers,
        executionID: String? = nil,
        onApplied: @escaping () -> Void
    ) {
        guard !RestoreCoordinator.shared.isRestoring else {
            ToastManager.shared.show("A restore is in progress", style: .warning)
            return
        }
        if let previousExecutionID = currentExecutionID, previousExecutionID != executionID {
            Task { await executionStore.markCancelled(id: previousExecutionID) }
        }
        self.onApplied = onApplied
        self.currentAppID = applicationID
        self.currentExecutionID = executionID

        let delegate = makeNavDelegate(
            answers: answers,
            company: company,
            role: role
        )

        if let existing = window, let webView {
            // Reuse the native window, but replace all job-specific state.
            // The previous delegate captures the old answers and application ID.
            existing.title = "Assist Apply — \(company)"
            webView.navigationDelegate = delegate
            navDelegate = delegate
            existing.makeKeyAndOrderFront(nil)
            webView.load(URLRequest(url: url))
            return
        }

        // Configure the WebView. We inject a message handler so the fill
        // script can report success back to us.
        let config = WKWebViewConfiguration()
        let userContent = WKUserContentController()
        userContent.add(AssistApplyMessageHandler(controller: self), name: "landitFillResult")
        config.userContentController = userContent
        // Share cookies with the default data store so users who are already
        // logged into LinkedIn/Lever stay logged in inside our window.
        config.websiteDataStore = .default()

        // Enable JavaScript and popups so ATS forms work properly
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let frame = NSRect(x: 0, y: 0, width: 1100, height: 800)
        let web = WKWebView(frame: frame, configuration: config)
        web.allowsBackForwardNavigationGestures = true

        // UI delegate handles window.open(), JS alerts/confirms
        let uiDelegate = AssistApplyUIDelegate()
        web.uiDelegate = uiDelegate
        self.uiDelegateRef = uiDelegate

        web.navigationDelegate = delegate
        self.navDelegate = delegate

        let win = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Assist Apply — \(company)"
        win.contentView = web
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = AssistApplyWindowDelegate.shared

        self.window = win
        self.webView = web

        web.load(URLRequest(url: url))
        win.makeKeyAndOrderFront(nil)
    }

    private func makeNavDelegate(
        answers: ApplicationAnswers,
        company: String,
        role: String
    ) -> AssistApplyNavDelegate {
        AssistApplyNavDelegate(
            answers: answers,
            company: company,
            role: role,
            logger: logger,
            onSubmissionDetected: { [weak self] url in
                self?.didDetectSubmission(at: url)
            }
        )
    }

    /// A confirmation-page heuristic is only a prompt. The user must confirm
    /// before the execution ledger or application status becomes submitted.
    private func didDetectSubmission(at url: URL) {
        guard let executionID = currentExecutionID else { return }
        Task { await executionStore.markSubmissionDetected(id: executionID, observedURL: url.absoluteString) }

        let alert = NSAlert()
        alert.messageText = "Possible application submission detected"
        alert.informativeText = "Landit found a confirmation page. Did you personally click Submit for \(currentAppID ?? "this application")?"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Yes, mark Applied")
        alert.addButton(withTitle: "Not yet")

        if alert.runModal() == .alertFirstButtonReturn {
            Task { @MainActor in
                await executionStore.confirmSubmitted(id: executionID, observedURL: url.absoluteString)
                onApplied?()
                onApplied = nil
            }
        } else {
            ToastManager.shared.show("Submission was not marked — review the browser before continuing", style: .warning)
        }
    }

    /// Called from the JS message handler when the fill script reports
    /// how many fields it filled. Shows a toast.
    func didReceiveFillResult(_ result: [String: Any]) {
        let ats = (result["ats"] as? String) ?? "unknown"
        let filled = (result["filled"] as? Int) ?? 0
        logger.info("Assist fill done: ats=\(ats) filled=\(filled)")
        if let executionID = currentExecutionID {
            let filledFields = result["filled_fields"] as? [String] ?? []
            let skippedFields = result["skipped_fields"] as? [String] ?? []
            Task {
                await executionStore.markFilled(
                    id: executionID,
                    filledCount: filled,
                    filledFields: filledFields,
                    skippedFields: skippedFields,
                    observedURL: webView?.url?.absoluteString
                )
            }
        }
        ToastManager.shared.show(
            filled > 0
                ? "Filled \(filled) fields on \(ats.capitalized) — review and Submit"
                : "No fields were filled on \(ats.capitalized) — review the form manually",
            style: filled > 0 ? .success : .warning
        )
    }

    /// Called by the window delegate on close. Clears the window ref so the
    /// next `open(...)` creates a fresh one.
    fileprivate func didCloseWindow() {
        if let executionID = currentExecutionID {
            Task { await executionStore.markCancelled(id: executionID) }
        }
        window = nil
        webView = nil
        navDelegate = nil
        uiDelegateRef = nil
        currentAppID = nil
        currentExecutionID = nil
        onApplied = nil
    }
}

// MARK: - Nav delegate

/// Injects the fill script after each navigation and watches for submission.
@MainActor
private final class AssistApplyNavDelegate: NSObject, WKNavigationDelegate {
    private let answers: ApplicationAnswers
    private let company: String
    private let role: String
    private let logger: Logger
    private let onSubmissionDetected: (URL) -> Void
    private var formSubmissionPending = false
    private var pendingSubmissionATS: ATSKind?

    init(
        answers: ApplicationAnswers,
        company: String,
        role: String,
        logger: Logger,
        onSubmissionDetected: @escaping (URL) -> Void
    ) {
        self.answers = answers
        self.company = company
        self.role = role
        self.logger = logger
        self.onSubmissionDetected = onSubmissionDetected
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url else { return }

        // Only accept a confirmation URL after WebKit reported a user form
        // submission. A direct visit, SSO redirect, or ordinary link must not
        // change the application status.
        let urlStr = url.absoluteString.lowercased()
        if formSubmissionPending,
           let pendingSubmissionATS,
           ATSDetector.isCompatibleApplicationURL(url, with: pendingSubmissionATS),
           (urlStr.contains("/thank") || urlStr.contains("/confirmation")
            || urlStr.contains("/submitted") || urlStr.contains("/success")) {
            formSubmissionPending = false
            self.pendingSubmissionATS = nil
            onSubmissionDetected(url)
            return
        }

        let ats = ATSDetector.detect(url: url)
        guard ATSDetector.isCompatibleApplicationURL(url, with: ats) else {
            logger.info("Skipping fill outside a maintained ATS origin")
            return
        }
        guard let script = ATSFillScripts.script(
            for: ats,
            answersJSON: answers.asCommonAnswersJSON()
        ) else {
            logger.info("No fill script for ATS \(ats.rawValue)")
            return
        }

        // Delay slightly — React-rendered forms (Lever, Ashby) finish painting
        // a frame or two after didFinish. 500ms is a boring-but-reliable wait.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            webView.evaluateJavaScript(script) { [weak self] _, error in
                if let error {
                    self?.logger.error("Fill script error: \(error.localizedDescription)")
                }
            }
        }
    }

    // Allow all navigation — ATS sites redirect through SSO, OAuth, CDN domains
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .formSubmitted,
           navigationAction.targetFrame?.isMainFrame == true {
            let currentURL = webView.url
            let currentATS = currentURL.map { ATSDetector.detect(url: $0) } ?? .unknown
            formSubmissionPending = currentATS.hasFillScript
            pendingSubmissionATS = formSubmissionPending ? currentATS : nil
        }
        decisionHandler(.allow)
    }
}

// MARK: - Message handler

/// Receives messages from the injected JS's `__landitReport()` callback.
/// Forwards them back to the controller for toast display.
private final class AssistApplyMessageHandler: NSObject, WKScriptMessageHandler {
    weak var controller: AssistApplyWindowController?

    init(controller: AssistApplyWindowController) {
        self.controller = controller
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let dict = message.body as? [String: Any] else { return }
        Task { @MainActor in
            self.controller?.didReceiveFillResult(dict)
        }
    }
}

// MARK: - UI delegate

/// Handles JavaScript alerts, confirms, popups, and window.open() so that
/// ATS forms work inside our WKWebView.
@MainActor
private final class AssistApplyUIDelegate: NSObject, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Load target="_blank" links in the same view
        if navigationAction.targetFrame == nil || !navigationAction.targetFrame!.isMainFrame {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
        completionHandler()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = prompt
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        if alert.runModal() == .alertFirstButtonReturn {
            completionHandler(field.stringValue)
        } else {
            completionHandler(nil)
        }
    }
}

// MARK: - Window delegate

/// A shared NSWindowDelegate — we use a class-level singleton because NSWindow's
/// delegate must be an NSObject and we already hold state on the controller.
@MainActor
private final class AssistApplyWindowDelegate: NSObject, NSWindowDelegate {
    static let shared = AssistApplyWindowDelegate()

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            AssistApplyWindowController.shared.didCloseWindow()
        }
    }
}
