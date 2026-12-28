import Foundation

/// Explicitly saved on this Mac. Do not persist provider switches, credentials,
/// custom page URLs, scheduler permissions or the actual search results.
struct SavedJobSearch: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let name: String
    let roles: [String]
    let locations: [String]
    let remoteOnly: Bool
    let radius: Int
    let limit: Int
    let country: String
    let seniority: String
    let order: String
    let pages: Int

    static func distinct(_ text: String) -> [String] {
        var seen: Set<String> = []
        return text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}

@MainActor @Observable
final class SavedSearchLibrary {
    private let defaults: UserDefaults
    private static let key = "landit.savedSearches.v1"
    private(set) var items: [SavedJobSearch]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([SavedJobSearch].self, from: $0)
        } ?? []
    }

    func add(_ item: SavedJobSearch) throws {
        guard !item.name.isEmpty, item.name.count <= 64, !item.roles.isEmpty,
              item.roles.count <= QueryExpander.maxUserQueries else { throw LibraryError.invalid }
        guard !items.contains(where: { $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame })
        else { throw LibraryError.duplicate }
        try store([item] + items)
    }

    func remove(id: UUID) throws { try store(items.filter { $0.id != id }) }

    private func store(_ next: [SavedJobSearch]) throws {
        defaults.set(try JSONEncoder().encode(next), forKey: Self.key)
        items = next
    }

    enum LibraryError: LocalizedError {
        case invalid, duplicate
        var errorDescription: String? {
            switch self {
            case .invalid: return "Use a name up to 64 characters and choose one to five roles."
            case .duplicate: return "A search with this name already exists. Choose another name."
            }
        }
    }
}

extension SourcesConfigViewModel {
    var roles: [String] { SavedJobSearch.distinct(searchQueries + "\n" + roleDraft) }
    var places: [String] { SavedJobSearch.distinct(locations + "\n" + locationDraft) }

    func savedSearch(name: String) -> SavedJobSearch {
        let settings = selection.himalayas
        return SavedJobSearch(id: UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                              roles: roles, locations: places, remoteOnly: remoteOnly,
                              radius: Int(distanceMiles), limit: Int(resultsPerQuery),
                              country: settings.country, seniority: settings.seniority,
                              order: settings.order.rawValue, pages: settings.pages)
    }

    func restoreSearch(_ search: SavedJobSearch) {
        guard !isRunning else { return }
        roleDraft = ""
        locationDraft = ""
        searchQueries = search.roles.joined(separator: "\n")
        locations = search.locations.joined(separator: "\n")
        remoteOnly = search.remoteOnly
        distanceMiles = Double(max(5, min(200, search.radius)))
        resultsPerQuery = Double(max(5, min(100, search.limit)))
        var settings = selection.himalayas
        if search.country.isEmpty || HimalayasSettings.countries.contains(search.country) { settings.country = search.country }
        settings.seniority = HimalayasSettings.levels.contains(search.seniority) ? search.seniority : ""
        settings.order = HimalayasSettings.Order(rawValue: search.order) ?? .relevant
        settings.pages = max(1, min(3, search.pages))
        selection.himalayas = settings
        lastResult = nil
        lastRunTimestamp = nil
        errorMessage = nil
        statusMessage = ""
    }
}
