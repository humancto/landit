import Foundation

/// A one-line-per-crash summary extracted from a macOS `.ips` crash report.
struct CrashReportSummary: Equatable, Sendable, Identifiable {
    var id: String { fileName }
    let fileName: String
    let date: Date?
    let processName: String?
    let bundleID: String?
    let appVersion: String?
    let exceptionType: String?
    let signal: String?
    let subtype: String?
    let terminationReason: String?
    let faultingFrame: String?

    /// "EXC_BAD_ACCESS (SIGSEGV) KERN_INVALID_ADDRESS at 0x0 in Landit: foo()".
    var exceptionSummary: String {
        var parts: [String] = []
        if let exceptionType { parts.append(exceptionType) }
        if let signal { parts.append("(\(signal))") }
        if let subtype, !subtype.isEmpty { parts.append(subtype) }
        if parts.isEmpty, let terminationReason { parts.append(terminationReason) }
        if parts.isEmpty { parts.append("Unknown exception") }
        if let faultingFrame { parts.append("in \(faultingFrame)") }
        return parts.joined(separator: " ")
    }
}

/// Parses macOS `.ips` crash reports (a one-line JSON header followed by a
/// JSON body) and finds the most recent ones for a bundle id.
enum CrashReportParser {
    static let landitBundleID = "com.landit.app"
    static let landitProcessName = "Landit"
    static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)

    /// Largest report we read; real ones are tens to hundreds of KB.
    static let maxFileSize = 4 * 1024 * 1024

    static func parse(contents: String, fileName: String, fallbackDate: Date? = nil) -> CrashReportSummary? {
        let headerLine: Substring
        let bodyText: Substring
        if let newline = contents.firstIndex(of: "\n") {
            headerLine = contents[..<newline]
            bodyText = contents[contents.index(after: newline)...]
        } else {
            headerLine = Substring(contents)
            bodyText = ""
        }
        guard let header = jsonObject(headerLine) else { return nil }
        let body = jsonObject(bodyText) ?? [:]

        let bundleInfo = body["bundleInfo"] as? [String: Any]
        let bundleID = (header["bundleID"] as? String) ?? (bundleInfo?["CFBundleIdentifier"] as? String)
        let processName = (body["procName"] as? String)
            ?? (header["app_name"] as? String) ?? (header["name"] as? String)
        let appVersion = nonEmpty(header["app_version"] as? String)
            ?? nonEmpty(bundleInfo?["CFBundleShortVersionString"] as? String)

        let timestamp = (header["timestamp"] as? String) ?? (body["captureTime"] as? String)
        let date = timestamp.flatMap(parseTimestamp) ?? fallbackDate

        let exception = body["exception"] as? [String: Any]
        let termination = body["termination"] as? [String: Any]
        let terminationReason = nonEmpty(termination?["indicator"] as? String)
            ?? nonEmpty(termination?["reason"] as? String)

        return CrashReportSummary(
            fileName: fileName,
            date: date,
            processName: processName,
            bundleID: bundleID,
            appVersion: appVersion,
            exceptionType: nonEmpty(exception?["type"] as? String),
            signal: nonEmpty(exception?["signal"] as? String),
            subtype: nonEmpty(exception?["subtype"] as? String),
            terminationReason: terminationReason,
            faultingFrame: faultingFrame(body: body, preferredImage: processName)
        )
    }

    /// The newest `limit` reports for `bundleID` in `directory`, newest first.
    /// Only files named `<processName>-*.ips` are opened, so unrelated apps'
    /// crash reports are never read.
    static func recentReports(
        in directory: URL = defaultDirectory,
        bundleID: String = landitBundleID,
        processName: String = landitProcessName,
        limit: Int = 5,
        fileManager: FileManager = .default
    ) -> [CrashReportSummary] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }

        let candidates = urls
            .filter { $0.pathExtension == "ips" && $0.lastPathComponent.hasPrefix("\(processName)-") }
            .map { url -> (URL, Date) in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return (url, values?.contentModificationDate ?? .distantPast)
            }
            .sorted { $0.1 > $1.1 }

        var results: [CrashReportSummary] = []
        for (url, modified) in candidates {
            guard results.count < limit else { break }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= maxFileSize,
                  let data = fileManager.contents(atPath: url.path),
                  let text = String(data: data, encoding: .utf8),
                  let summary = parse(contents: text, fileName: url.lastPathComponent, fallbackDate: modified),
                  summary.bundleID == bundleID
                    // An unbundled dev binary (swift build output) has no bundleID.
                    || (summary.bundleID == nil && summary.processName == processName)
            else { continue }
            results.append(summary)
        }
        return results
    }

    // MARK: - Helpers

    private static func jsonObject(_ text: Substring) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    static func parseTimestamp(_ value: String) -> Date? {
        for format in ["yyyy-MM-dd HH:mm:ss.SSSS Z", "yyyy-MM-dd HH:mm:ss.SS Z", "yyyy-MM-dd HH:mm:ss Z"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    /// First symbolicated frame of the faulting thread, preferring frames from
    /// the app's own image ("Landit: AIProviderRouter.resolve(feature:)").
    private static func faultingFrame(body: [String: Any], preferredImage: String?) -> String? {
        guard let threads = body["threads"] as? [[String: Any]], !threads.isEmpty else { return nil }
        let index = (body["faultingThread"] as? Int) ?? threads.firstIndex { ($0["triggered"] as? Bool) == true } ?? 0
        guard threads.indices.contains(index),
              let frames = threads[index]["frames"] as? [[String: Any]] else { return nil }
        let images = body["usedImages"] as? [[String: Any]] ?? []

        func describe(_ frame: [String: Any]) -> String? {
            guard let symbol = frame["symbol"] as? String else { return nil }
            if let imageIndex = frame["imageIndex"] as? Int, images.indices.contains(imageIndex),
               let name = images[imageIndex]["name"] as? String {
                return "\(name): \(symbol)"
            }
            return symbol
        }

        if let preferredImage,
           let own = frames.first(where: { frame in
               guard let imageIndex = frame["imageIndex"] as? Int, images.indices.contains(imageIndex) else { return false }
               return (images[imageIndex]["name"] as? String) == preferredImage && frame["symbol"] != nil
           }) {
            return describe(own)
        }
        return frames.lazy.compactMap(describe).first
    }
}
