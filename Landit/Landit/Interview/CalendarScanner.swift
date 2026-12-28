import EventKit
import Foundation

struct CalendarEvent: Identifiable, Sendable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let location: String?
    let notes: String?
    let url: String?
    let calendarName: String
    let isAllDay: Bool

    var company: String {
        // Try to extract company from title
        let keywords = ["interview", "screen", "call", "round", "chat", "meet", "sync"]
        let lower = title.lowercased()
        for keyword in keywords {
            if let range = lower.range(of: keyword) {
                // Check for "Company - Interview" or "Interview with Company" or "Interview @ Company"
                let before = String(title[title.startIndex..<range.lowerBound]).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
                if !before.isEmpty && before.count > 2 {
                    return before
                }
                // Check after keyword
                let afterStart = range.upperBound
                if afterStart < title.endIndex {
                    var after = String(title[afterStart...]).trimmingCharacters(in: .whitespaces)
                    // Remove common prefixes
                    for prefix in ["with ", "at ", "@ ", "- ", "— ", ": "] {
                        if after.lowercased().hasPrefix(prefix) {
                            after = String(after.dropFirst(prefix.count))
                            break
                        }
                    }
                    let cleaned = after.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
                    if !cleaned.isEmpty && cleaned.count > 2 {
                        return cleaned
                    }
                }
            }
        }
        return ""
    }

    var daysUntil: Int {
        Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: startDate)).day ?? 0
    }

    var timeString: String {
        if isAllDay { return "All day" }
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f.string(from: startDate)
    }

    var dateString: String {
        let f = DateFormatter()
        f.dateFormat = "EEE, MMM d"
        return f.string(from: startDate)
    }

    var durationMinutes: Int {
        Int(endDate.timeIntervalSince(startDate) / 60)
    }
}

@MainActor @Observable
final class CalendarScanner {
    var events: [CalendarEvent] = []
    var isAuthorized = false
    var authorizationStatus: String = "Not Requested"
    var isScanning = false

    private let eventStore = EKEventStore()

    private let interviewKeywords = [
        "interview", "phone screen", "technical screen", "coding challenge",
        "onsite", "on-site", "final round", "panel", "behavioral",
        "system design", "hiring manager", "recruiter call", "recruiter screen",
        "culture fit", "take-home", "presentation", "case study",
        "coffee chat", "informational", "intro call"
    ]

    func requestAccess() async {
        do {
            let granted = try await eventStore.requestFullAccessToEvents()
            isAuthorized = granted
            authorizationStatus = granted ? "Authorized" : "Denied"
            if granted {
                await scanCalendar()
            }
        } catch {
            authorizationStatus = "Error: \(error.localizedDescription)"
        }
    }

    func checkStatus() {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            isAuthorized = true
            authorizationStatus = "Authorized"
        case .denied, .restricted:
            isAuthorized = false
            authorizationStatus = "Denied"
        case .notDetermined:
            isAuthorized = false
            authorizationStatus = "Not Requested"
        case .writeOnly:
            isAuthorized = false
            authorizationStatus = "Write Only (need full access)"
        @unknown default:
            authorizationStatus = "Unknown"
        }
    }

    func scanCalendar() async {
        guard isAuthorized else { return }
        isScanning = true
        defer { isScanning = false }

        let now = Date()
        let endDate = Calendar.current.date(byAdding: .month, value: 2, to: now)!
        let predicate = eventStore.predicateForEvents(withStart: now, end: endDate, calendars: nil)
        let ekEvents = eventStore.events(matching: predicate)

        // Also load pipeline companies for matching
        let appStore = ApplicationStore(database: AppDatabase.shared)
        let pipelineCompanies: Set<String>
        // Fictional sample companies (KIN-18) must never match a real event.
        if let apps = try? await appStore.fetchAll(limit: 500, includeSample: false) {
            pipelineCompanies = Set(apps.map { $0.company.lowercased() })
        } else {
            pipelineCompanies = []
        }

        var matched: [CalendarEvent] = []
        for event in ekEvents {
            let titleLower = event.title?.lowercased() ?? ""
            let notesLower = (event.notes ?? "").lowercased()
            let locationLower = (event.location ?? "").lowercased()

            // Check keyword match in title or notes
            let keywordMatch = interviewKeywords.contains { keyword in
                titleLower.contains(keyword) || notesLower.contains(keyword)
            }

            // Check if any pipeline company appears in the event
            let companyMatch = pipelineCompanies.contains { company in
                !company.isEmpty && (titleLower.contains(company) || notesLower.contains(company) || locationLower.contains(company))
            }

            if keywordMatch || companyMatch {
                let calEvent = CalendarEvent(
                    id: event.eventIdentifier ?? UUID().uuidString,
                    title: event.title ?? "Untitled",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    location: event.location,
                    notes: event.notes,
                    url: event.url?.absoluteString,
                    calendarName: event.calendar?.title ?? "",
                    isAllDay: event.isAllDay
                )
                matched.append(calEvent)
            }
        }

        events = matched.sorted { $0.startDate < $1.startDate }
    }

    func addToCountdowns(_ event: CalendarEvent) async {
        let store = CountdownStore(database: AppDatabase.shared)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"

        let item = InterviewCountdownItem(
            id: UUID().uuidString,
            company: event.company.isEmpty ? event.title : event.company,
            role: event.company.isEmpty ? "" : event.title,
            interviewDate: formatter.string(from: event.startDate),
            notificationsEnabled: true,
            createdAt: CachedFormatters.iso8601.string(from: Date())
        )
        try? await store.save(item)
    }
}
