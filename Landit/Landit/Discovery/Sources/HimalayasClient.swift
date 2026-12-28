import Foundation

enum HimalayasError: LocalizedError {
    case limited, unavailable, malformed, closed, restricted

    var errorDescription: String? {
        switch self {
        case .limited: return "Himalayas is rate limited. Other sources can still run."
        case .unavailable: return "Himalayas is unavailable. Try again later."
        case .malformed: return "Himalayas returned an invalid listing or response."
        case .closed: return "This Himalayas listing is no longer available."
        case .restricted: return "Himalayas listings stay on this Mac and cannot be sent to an AI provider."
        }
    }
}

/// The anonymous endpoint has a shared allowance. Cache only in memory, and
/// share requests across scheduled and manual runs. No cookies or redirects.
actor HimalayasClient {
    static let shared = HimalayasClient()
    private let session: URLSession
    private let clock: @Sendable () -> Date
    private var retryAt = Date.distantPast
    private var cache: [URL: (until: Date, data: Data)] = [:]
    private var pending: [URL: Task<Data, Error>] = [:]
    private var closedUntil: [String: Date] = [:]

    init(session: URLSession = CredentialSession.shared, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.session = session
        self.clock = clock
    }

    func isClosed(_ guid: String) -> Bool { (closedUntil[guid] ?? .distantPast) > clock() }

    func page(_ url: URL) async throws -> HimalayasPage {
        let data = try await request(url, ttl: 3600)
        guard let page = try? JSONDecoder().decode(HimalayasPage.self, from: data) else {
            cache[url] = nil
            throw HimalayasError.malformed
        }
        return page
    }

    /// Check the official job endpoint before opening Apply. A transient
    /// network failure is never evidence that a listing closed.
    func verifiedApplyURL(guid: String) async throws -> URL {
        guard let jobURL = HimalayasListing.canonical(guid),
              let url = URL(string: "https://himalayas.app/jobs/api" + jobURL.path) else {
            throw HimalayasError.malformed
        }
        guard !isClosed(guid) else { throw HimalayasError.closed }
        struct Detail: Decodable { let job: HimalayasListing }
        do {
            let data = try await request(url, ttl: 900, detail: true)
            guard let listing = try? JSONDecoder().decode(Detail.self, from: data).job,
                  listing.guid == guid, let link = listing.applyURL else {
                cache[url] = nil
                throw HimalayasError.malformed
            }
            guard listing.expiryDate > clock().timeIntervalSince1970 else { throw HimalayasError.closed }
            return link
        } catch HimalayasError.closed {
            closedUntil = closedUntil.filter { $0.value > clock() }
            closedUntil[guid] = clock().addingTimeInterval(3600)
            cache[url] = nil
            throw HimalayasError.closed
        }
    }

    private func request(_ url: URL, ttl: TimeInterval, detail: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        guard url.scheme == "https", url.host == "himalayas.app", url.port == nil,
              url.user == nil, url.password == nil else { throw HimalayasError.malformed }
        let now = clock()
        if let item = cache[url], item.until > now { return item.data }
        if let task = pending[url] { return try await task.value }
        guard now >= retryAt else { throw HimalayasError.limited }
        let task = Task {
            var request = URLRequest(url: url, timeoutInterval: 12)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let response: (Data, URLResponse)
            do { response = try await session.data(for: request) }
            catch { throw HimalayasError.unavailable }
            guard let http = response.1 as? HTTPURLResponse else { throw HimalayasError.unavailable }
            switch http.statusCode {
            case 200:
                guard response.0.count <= 4_000_000 else { throw HimalayasError.malformed }
                return response.0
            case 429:
                let value = http.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces) ?? ""
                let date = DateFormatter()
                date.locale = Locale(identifier: "en_US_POSIX")
                date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                let pause = Int(value).map(Double.init) ?? date.date(from: value)?.timeIntervalSince(clock()) ?? 900
                retryAt = max(retryAt, clock().addingTimeInterval(max(1, pause)))
                throw HimalayasError.limited
            case 404, 410:
                throw detail ? HimalayasError.closed : HimalayasError.unavailable
            default: throw HimalayasError.unavailable
            }
        }
        pending[url] = task
        defer { pending[url] = nil }
        let data = try await task.value
        cache = cache.filter { $0.value.until > clock() }
        while cache.count >= 32 || cache.values.reduce(data.count, { $0 + $1.data.count }) > 12_000_000 {
            guard let oldest = cache.min(by: { $0.value.until < $1.value.until })?.key else { break }
            cache[oldest] = nil
        }
        cache[url] = (clock().addingTimeInterval(ttl), data)
        try Task.checkCancellation()
        return data
    }
}
