import SwiftUI

/// Use a local monogram. Merely browsing saved jobs should never send a
/// company name or an inferred domain to a logo lookup service.
struct JobRowView: View {
    let application: Application
    var selected = false

    var body: some View {
        let status = ApplicationStatus(rawValue: application.status) ?? .discovered
        HStack(alignment: .top, spacing: 11) {
            EmployerMark(name: application.cleanCompany)
            VStack(alignment: .leading, spacing: 4) {
                Text(application.cleanTitle)
                    .font(.body.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text([application.cleanCompany, application.cleanLocation].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(selected ? Color.landitTextPrimary : Color.landitTextSecondary).lineLimit(1)
                HStack(spacing: 9) {
                    if application.isHimalayas {
                        Link("Himalayas", destination: URL(string: "https://himalayas.app/")!)
                            .buttonStyle(.borderless)
                    } else if application.platform != "manual" {
                        Text(Self.platformLabel(application.platform)).lineLimit(1)
                    }
                    if let salary = salary {
                        Text(salary).foregroundStyle(Color.landitGreen).monospacedDigit().lineLimit(1)
                    }
                    if !application.notes.isEmpty {
                        Image(systemName: "note.text").accessibilityLabel("Has notes").help("Has notes")
                    }
                }
                .foregroundStyle(selected ? Color.landitTextPrimary : Color.landitTextSecondary).font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 8) {
                StatusPill(text: status.trackerLabel, color: selected ? .landitTextPrimary : status.color)
                if let score = application.matchScore { ScoreBadge(score: score) }
            }
            .fixedSize()
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .help(application.cleanTitle + " · " + application.cleanCompany)
    }

    private var salary: String? {
        func amount(_ n: Int) -> String { n >= 1000 ? "$\(n / 1000)k" : "$\(n)" }
        switch (application.salaryMin, application.salaryMax) {
        case let (low?, high?): return "\(amount(low))–\(amount(high))"
        case let (low?, _): return "\(amount(low))+"
        case let (_, high?): return "Up to \(amount(high))"
        default: return nil
        }
    }

    static func platformLabel(_ platform: String) -> String {
        let name = platform.replacingOccurrences(of: "jobspy_", with: "")
        switch name {
        case "himalayas": return "Himalayas"
        case "linkedin": return "LinkedIn"
        case "remoteok": return "RemoteOK"
        case "hackernews": return "Hacker News"
        case "career_page", "careerpage": return "Career page"
        case "manual": return "Added by you"
        case "sample": return "Example"
        default: return name.capitalized
        }
    }
}
