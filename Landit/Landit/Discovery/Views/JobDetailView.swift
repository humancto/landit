import SwiftUI
import AppKit

struct JobDetailView: View {
    let application: Application
    let store: ApplicationStore
    @State private var editing: Application?
    var onStatusChange: ((ApplicationStatus) -> Void)? = nil
    @State private var showCopied = false

    private var statusEnum: ApplicationStatus {
        ApplicationStatus(rawValue: application.status) ?? .discovered
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                header
                if application.isHimalayas { HimalayasDetailsView(application: application) }
                actionsSection
                if application.platform != "sample" { tracking }
                if application.matchScore != nil { scoreSection }
                if !application.isClosedHimalayas(), !application.description.isEmpty { descriptionSection }
                if !application.coverLetter.isNilOrEmpty { coverLetterSection }
                if !linkedRecordings.isEmpty { linkedRecordingsSection }
            }
            .padding(LanditSpacing.xl)
        }
        .sheet(item: $editing) { TrackingEditor(original: $0, store: store) }
        .task(id: application.id) {
            linkedRecordings = (try? await VideoRecordingStore.shared.fetchByApplicationId(application.id)) ?? []
        }
    }

    private var tracking: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("My notes", systemImage: "note.text").font(.headline)
                Spacer()
                Button(application.notes.isEmpty ? "Add notes" : "Edit") { editing = application }
                    .buttonStyle(.link)
            }
            if !application.notes.isEmpty {
                Text(application.notes).textSelection(.enabled)
            }
            if statusEnum == .applied || statusEnum == .interviewing {
                Divider()
                Button { editing = application } label: {
                    if let stamp = application.followUpDate, let date = CachedFormatters.iso8601.date(from: stamp) {
                        Label("Follow up \(date.formatted(date: .abbreviated, time: .shortened))", systemImage: "bell")
                    } else {
                        Label("Schedule follow-up", systemImage: "bell.badge")
                    }
                }
                .buttonStyle(.link)
            }
        }
        .landitCard()
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text(application.cleanTitle)
                        .font(.landitPageTitle)
                        .foregroundStyle(Color.landitTextPrimary)
                    HStack(spacing: LanditSpacing.sm) {
                        Text(application.cleanCompany)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.landitTextSecondary)
                        if let location = application.cleanLocation {
                            Text("·")
                                .foregroundStyle(Color.landitTextSecondary)
                            Text(location)
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                    }
                }
                Spacer()
                if let score = application.matchScore {
                    VStack(spacing: 4) {
                        Text("\(score)")
                            .font(.landitHeroNumber)
                            .foregroundStyle(scoreColor(score))
                        Text("Match")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                }
            }

            FlowLayout(spacing: 8) {
                StatusPill(text: statusEnum.trackerLabel, color: statusEnum.color)
                if !application.isHimalayas {
                    if application.platform != "manual" { Text(JobRowView.platformLabel(application.platform)) }
                    if let salary = formatSalaryRange(min: application.salaryMin, max: application.salaryMax) {
                        Text(salary).foregroundStyle(Color.landitGreen)
                    }
                }
                if let posted = application.datePosted, !posted.isEmpty {
                    Text("Posted \(posted.prefix(10))")
                } else if let date = CachedFormatters.iso8601.date(from: application.discoveredAt) {
                    Text("Added \(date, style: .date)")
                }
            }
            .font(.callout).foregroundStyle(Color.landitTextSecondary)
        }
    }

    private var scoreSection: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("Score Breakdown")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)

            if let reasoning = application.reasoning, !reasoning.isEmpty {
                Text(reasoning)
                    .font(.landitBody)
                    .foregroundStyle(Color.landitTextSecondary)
            }

            HStack(alignment: .top, spacing: LanditSpacing.lg) {
                skillList(title: "Matching Skills", items: decodeJSON(application.skillOverlap), color: .landitGreen, icon: "checkmark.circle.fill")
                skillList(title: "Missing Skills", items: decodeJSON(application.missingSkills), color: .landitYellow, icon: "exclamationmark.triangle.fill")
                skillList(title: "Red Flags", items: decodeJSON(application.redFlags), color: .landitRed, icon: "xmark.circle.fill")
            }

            if !application.improveMatch.isEmpty {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("How to Improve")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitBlue)
                    Text(application.improveMatch)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .padding(LanditSpacing.md)
                .background(Color.landitBlue.opacity(0.08))
                .cornerRadius(LanditRadius.md)
            }
        }
        .landitCard()
    }

    // MARK: - Description

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            Text("Job Description")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)
            Text(application.description.isEmpty ? "No description available" : application.cleanDescription)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextSecondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }

    // MARK: - Cover Letter

    private var coverLetterSection: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Text("Generated Cover Letter")
                    .font(.landitSectionHeader)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()
                Button {
                    if let cl = application.coverLetter {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cl, forType: .string)
                        showCopied = true
                    }
                } label: {
                    Label(showCopied ? "Copied!" : "Copy", systemImage: showCopied ? "checkmark" : "doc.on.doc")
                        .font(.landitCaption)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .foregroundStyle(showCopied ? Color.landitGreen : Color.landitBlue)
                .onChange(of: showCopied) { _, newVal in
                    if newVal {
                        Task { try? await Task.sleep(for: .seconds(1.5)); showCopied = false }
                    }
                }
            }
            Text(application.coverLetter ?? "")
                .font(.landitBody)
                .foregroundStyle(Color.landitTextSecondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }

    // MARK: - Actions

    // MARK: - Linked Recordings

    @State private var linkedRecordings: [VideoRecording] = []

    private var linkedRecordingsSection: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack {
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextSecondary)
                Text("Recordings")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()

                if !linkedRecordings.isEmpty {
                    Button {
                        VideoLibraryViewModel.shared.filterApplicationId = application.id
                        AppState.shared.selectedSection = .studio
                    } label: {
                        Text("View All")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.landitBlue)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }

            if linkedRecordings.isEmpty {
                Text("No recordings linked to this application")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
                    .padding(.vertical, LanditSpacing.xs)
            } else {
                ForEach(linkedRecordings) { recording in
                    HStack(spacing: LanditSpacing.sm) {
                        Image(systemName: recording.recordingMode.icon)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.landitTextSecondary)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recording.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.landitTextPrimary)
                                .lineLimit(1)
                            Text("\(recording.formattedDuration) — \(recording.recordingStatus.rawValue.capitalized)")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                        Spacer()
                        Button {
                            VideoLibraryViewModel.shared.selectedRecording = recording
                            AppState.shared.selectedSection = .studio
                        } label: {
                            Image(systemName: "arrow.right.circle")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.landitBlue)
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                    }
                    .padding(.vertical, LanditSpacing.xs)
                }
            }
        }
        .landitCard()
    }

    private var actionsSection: some View {
        FlowLayout(spacing: 10) {
            if application.isHimalayas {
                if application.url != nil && !application.isClosedHimalayas() {
                    HimalayasApplyButton(application: application).id(application.id)
                }
            } else if application.platform != "sample",
                      let url = application.applyUrl ?? application.url, let link = URL(string: url),
                      ["https", "http"].contains(link.scheme?.lowercased() ?? ""),
                      link.host != nil, link.user == nil, link.password == nil {
                Link(destination: link) {
                    Label("Open listing", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(LanditPrimaryButtonStyle(color: .routeAccent))
                let ats = ATSDetector.detect(url: link)
                if ats.hasFillScript && link.scheme == "https" {
                    Menu("Form assistance") {
                        Button("Assist Apply (\(ats.displayName))") { Task { await openAssistApply(url: link) } }
                        Button("Browser Fill") { Task { await openPlaywrightApply(url: link, ats: ats) } }
                    }.fixedSize()
                }
            }
            if let onStatusChange, !statusEnum.allowedTransitions.isEmpty {
                if let next = statusEnum.allowedTransitions.first, [.discovered, .matched, .applied, .interviewing].contains(statusEnum) {
                    Button(next.actionTitle) { onStatusChange(next) }
                        .buttonStyle(LanditSecondaryButtonStyle(color: .routeAccent))
                }
                Menu("Change stage") {
                    ForEach(statusEnum.allowedTransitions, id: \.self) { next in
                        Button(next.actionTitle) { onStatusChange(next) }
                    }
                }
                .fixedSize()
            }
        }
    }

    // MARK: - Assist Apply

    /// Open the Assist Apply WKWebView window for this job. Loads the answer
    /// vault from the profile, then hands off to `AssistApplyWindowController`.
    /// On successful submission the heuristic callback flips the app status
    /// to `.applied` via `onStatusChange`.
    @MainActor
    private func openAssistApply(url: URL) async {
        let profileStore = ProfileStore(database: AppDatabase.shared)
        let profile = (try? await profileStore.fetch())
        let answers = ApplicationAnswers.from(
            commonAnswersJSON: profile?.commonAnswers ?? ""
        )
        guard let context = await beginExecution(url: url, ats: ATSDetector.detect(url: url), mode: .assistWebView, answers: answers) else {
            return
        }
        AssistApplyWindowController.shared.open(
            url: url,
            applicationID: application.id,
            company: application.company,
            role: application.title,
            answers: answers,
            executionID: context.execution.id,
            onApplied: {
                // The controller asks for explicit confirmation after a
                // possible confirmation page; only then do we update status.
                onStatusChange?(.applied)
            }
        )
    }

    // MARK: - Playwright Apply

    /// Open a Playwright Chromium browser to fill the application form.
    /// The browser stays open for human review — the user clicks Submit.
    @MainActor
    private func openPlaywrightApply(url: URL, ats: ATSKind) async {
        let profileStore = ProfileStore(database: AppDatabase.shared)
        let profile = (try? await profileStore.fetch())
        let answers = ApplicationAnswers.from(
            commonAnswersJSON: profile?.commonAnswers ?? ""
        )
        guard let context = await beginExecution(url: url, ats: ats, mode: .playwright, answers: answers) else {
            return
        }
        ToastManager.shared.show("Opening Chromium — fill will start automatically", style: .info)
        let result = await PlaywrightApplyRunner.shared.run(
            url: url, ats: ats, answers: answers,
            company: application.company, role: application.title
        )
        let executionStore = ApplicationExecutionStore(database: AppDatabase.shared)
        if let error = result.error {
            await executionStore.markFailed(id: context.execution.id, errorMessage: error)
            ToastManager.shared.show(error, style: .error)
            return
        }

        await executionStore.markFilled(
            id: context.execution.id,
            filledCount: result.filledCount,
            filledFields: result.filledFields,
            skippedFields: result.skippedFields,
            observedURL: result.observedURL ?? url.absoluteString
        )

        if result.submitted {
            let observedURL = result.observedURL ?? url.absoluteString
            await executionStore.markSubmissionDetected(id: context.execution.id, observedURL: observedURL)
            await confirmSubmission(executionID: context.execution.id, observedURL: observedURL, store: executionStore)
        } else if result.filledCount > 0 {
            ToastManager.shared.show("Filled \(result.filledCount) fields — review and submit in browser", style: .success)
        } else {
            ToastManager.shared.show("No fields were filled — review the form manually", style: .warning)
        }
    }

    @MainActor
    private func beginExecution(
        url: URL,
        ats: ATSKind,
        mode: ApplicationExecutionMode,
        answers: ApplicationAnswers
    ) async -> (packet: ApplicationPacket, execution: ApplicationExecution)? {
        let preflight = answers.preflight()
        guard preflight.canOpen else {
            ToastManager.shared.show(preflight.errors.joined(separator: "; "), style: .error)
            return nil
        }
        if !preflight.warnings.isEmpty {
            ToastManager.shared.show("Review before submitting: \(preflight.warnings.joined(separator: "; "))", style: .warning)
        }

        let store = ApplicationExecutionStore(database: AppDatabase.shared)
        do {
            let packet = try await store.createPacket(applicationId: application.id, answers: answers)
            let execution = try await store.startExecution(
                applicationId: application.id,
                packet: packet,
                mode: mode,
                ats: ats,
                sourceURL: url
            )
            return (packet, execution)
        } catch {
            ToastManager.shared.show("Could not create the local application packet: \(error.localizedDescription)", style: .error)
            return nil
        }
    }

    @MainActor
    private func confirmSubmission(
        executionID: String,
        observedURL: String,
        store: ApplicationExecutionStore
    ) async {
        let alert = NSAlert()
        alert.messageText = "Possible application submission detected"
        alert.informativeText = "Did you personally click Submit in the visible browser? Landit will not mark this application submitted without your confirmation."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Yes, mark Applied")
        alert.addButton(withTitle: "Not yet")

        if alert.runModal() == .alertFirstButtonReturn {
            await store.confirmSubmitted(id: executionID, observedURL: observedURL)
            onStatusChange?(.applied)
        } else {
            ToastManager.shared.show("Submission was not marked — review the browser before continuing", style: .warning)
        }
    }

    // MARK: - Helpers

    private func skillList(title: String, items: [String], color: Color, icon: String) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(color)
            if items.isEmpty {
                Text("None")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
            } else {
                ForEach(items, id: \.self) { item in
                    HStack(spacing: 4) {
                        Image(systemName: icon)
                            .font(.system(size: 10))
                            .foregroundStyle(color)
                        Text(item)
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scoreColor(_ score: Int) -> Color {
        switch score {
        case 80...100: return .landitGreen
        case 60..<80: return .landitYellow
        default: return .landitRed
        }
    }

    private func decodeJSON(_ jsonString: String) -> [String] {
        guard let data = jsonString.data(using: .utf8),
              let array = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return array
    }

    private func formatSalaryRange(min: Int?, max: Int?) -> String? {
        guard min != nil || max != nil else { return nil }
        let fmt = { (val: Int) -> String in
            val >= 1000 ? "$\(val / 1000)k" : "$\(val)"
        }
        if let min, let max {
            return "\(fmt(min)) – \(fmt(max))"
        } else if let max {
            return "Up to \(fmt(max))"
        } else if let min {
            return "\(fmt(min))+"
        }
        return nil
    }
}

private extension Optional where Wrapped == String {
    var isNilOrEmpty: Bool {
        self?.isEmpty ?? true
    }
}
