import Foundation
import AppKit

/// Opens a pre-filled Gmail compose window in the user's default browser.
/// Intentionally uses the Gmail web compose URL so we don't need OAuth,
/// mail client configuration, or any credentials. The user stays in control —
/// they review, edit, and hit Send themselves.
///
/// Self-healing: if the Gmail URL is too large or the browser open fails,
/// we fall back to a `mailto:` link, which every Mac handles natively.
enum GmailComposer {
    /// Gmail imposes a practical URL length limit (~8KB total). We truncate
    /// the body a bit below that to leave room for the subject, recipient,
    /// and percent-encoding overhead.
    private static let maxBodyCharacters = 1800

    /// Open a Gmail compose window with a prefilled subject and body.
    /// Returns `true` if *something* opened (Gmail or mailto fallback),
    /// `false` only if the whole system refused to open anything.
    @discardableResult
    static func open(to recipient: String = "", subject: String, body: String) -> Bool {
        let safeBody = String(body.prefix(maxBodyCharacters))

        if let url = gmailURL(to: recipient, subject: subject, body: safeBody) {
            if NSWorkspace.shared.open(url) {
                return true
            }
            print("[GmailComposer] NSWorkspace refused Gmail URL, trying mailto")
        } else {
            print("[GmailComposer] Gmail URL construction failed, trying mailto")
        }

        // Fallback: mailto (works even if the user has no browser)
        if let mail = mailtoURL(to: recipient, subject: subject, body: safeBody) {
            return NSWorkspace.shared.open(mail)
        }

        print("[GmailComposer] Both Gmail and mailto failed to open")
        return false
    }

    // MARK: - URL construction

    private static func gmailURL(to: String, subject: String, body: String) -> URL? {
        var components = URLComponents(string: "https://mail.google.com/mail/")
        components?.queryItems = [
            URLQueryItem(name: "view", value: "cm"),
            URLQueryItem(name: "fs", value: "1"),
            URLQueryItem(name: "to", value: to),
            URLQueryItem(name: "su", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        return components?.url
    }

    private static func mailtoURL(to: String, subject: String, body: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = to
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url
    }
}
