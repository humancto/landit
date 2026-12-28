import SwiftUI

@MainActor @Observable
final class CoverLetterViewModel {
    static let shared = CoverLetterViewModel()

    var applications: [Application] = []
    var selectedAppId: String = ""
    var mode: CoverLetterMode = .generate
    var jobSource: JobSource = .pipeline
    var customJobDescription: String = ""
    var customCompany: String = ""
    var customRole: String = ""
    var generatedText: String = ""
    var existingText: String = ""
    var scoreResult: CoverLetterScoreResult?
    var isGenerating = false
    var isScoring = false
    var error: String?
    var showSaved = false
    var resumeText: String = ""
    var resumeMissing: Bool = false
    var resumeTooShort: Bool = false
    var analysisHistory: [AnalysisRecord] = []
    var previousScore: Int?

    private let database: AppDatabase
    private let analysisStore: AnalysisStore

    init(database: AppDatabase = .shared) {
        self.database = database
        analysisStore = AnalysisStore(database: database)
    }

    /// Minimum characters we require before sending a resume to the LLM. A
    /// few hundred chars is usually an almost-empty Profile where the user
    /// typed their name + email and called it done.
    static let minResumeChars = 400

    enum CoverLetterMode: String, CaseIterable {
        case generate = "Generate New"
        case score = "Score Existing"
    }

    enum JobSource: String, CaseIterable {
        case pipeline = "From Pipeline"
        case custom = "Paste Job Description"
    }

    var selectedApp: Application? {
        applications.first { $0.id == selectedAppId && !$0.isHimalayas }
    }

    var activeJobDescription: String {
        if jobSource == .pipeline {
            return selectedApp?.description ?? ""
        }
        return customJobDescription
    }

    var activeCompany: String {
        if jobSource == .pipeline {
            return selectedApp?.company ?? ""
        }
        return customCompany
    }

    var activeRole: String {
        if jobSource == .pipeline {
            return selectedApp?.title ?? ""
        }
        return customRole
    }

    var canGenerate: Bool {
        if jobSource == .pipeline {
            return selectedApp != nil
        }
        return !customJobDescription.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func loadApplications() async {
        let store = ApplicationStore(database: database)
        do {
            // Apply the same source restrictions as scoring before the result limit.
            applications = try await store.fetchAll(limit: 200, includeSample: false, forScoring: true)
        } catch {
            ToastManager.shared.show("Couldn't load applications for cover letter", style: .error)
            applications = []
        }
        if selectedApp == nil {
            selectedAppId = selectedAppId.isEmpty ? applications.first?.id ?? "" : ""
        }
        await refreshResumeStatus()
    }

    /// Reload the resume text from the profile and update the preflight flags.
    /// Called on view appear and after the user presumably added a resume.
    func refreshResumeStatus() async {
        let profileStore = ProfileStore(database: database)
        let profile = try? await profileStore.fetch()
        let text = profile?.resumeText ?? ""
        resumeText = text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        resumeMissing = trimmed.isEmpty
        resumeTooShort = !trimmed.isEmpty && trimmed.count < Self.minResumeChars
    }

    /// Pre-flight check — returns `true` if we have enough resume material to
    /// call the LLM. Sets `error` to a friendly message otherwise so the UI
    /// can surface the same resume-required banner regardless of which action
    /// the user took.
    private func preflightResume() -> Bool {
        if resumeMissing {
            error = "Add your resume in the Resume tab before generating a cover letter. The AI needs your experience to tailor the letter."
            return false
        }
        if resumeTooShort {
            error = "Your resume looks too short (\(resumeText.count) chars). Add a full resume in the Resume tab — at least \(Self.minResumeChars) characters so the AI has enough to work with."
            return false
        }
        return true
    }

    func generate() async {
        guard canGenerate else { return }
        // Refresh in case the user just added a resume in another tab
        await refreshResumeStatus()
        guard preflightResume() else { return }

        isGenerating = true
        error = nil
        defer { isGenerating = false }

        // Cover letter writing is reasoning-heavy → smart tier via the router.
        guard let resolved = AIClientFactory.client(for: .coverLetter) else {
            error = "Choose a local model or cloud provider in Settings → AI."
            return
        }

        let scorer = CoverLetterScorer(aiClient: resolved.client, modelID: resolved.modelID)

        do {
            generatedText = try await scorer.generate(
                jobDescription: activeJobDescription,
                company: activeCompany,
                role: activeRole,
                resumeText: resumeText
            )
        } catch {
            self.error = error.localizedDescription
        }
    }

    func scoreCoverLetter() async {
        if jobSource == .pipeline, !selectedAppId.isEmpty, selectedApp == nil {
            error = "Choose an available job before scoring this letter."
            return
        }
        let textToScore = mode == .generate ? generatedText : existingText
        guard !textToScore.isEmpty else { return }

        await refreshResumeStatus()
        guard preflightResume() else { return }

        isScoring = true
        error = nil
        defer { isScoring = false }

        // Cover letter scoring is fast review → smart tier (still reasoning-driven).
        guard let resolved = AIClientFactory.client(for: .coverLetterScoring) else {
            error = "Choose a local model or cloud provider in Settings → AI."
            return
        }

        let scorer = CoverLetterScorer(aiClient: resolved.client, modelID: resolved.modelID)

        do {
            let result = try await scorer.score(
                coverLetterText: textToScore,
                jobDescription: activeJobDescription,
                resumeText: resumeText
            )
            scoreResult = result

            // Persist to DB
            let docId = coverLetterDocId
            try? await analysisStore.save(
                type: "coverLetterScore",
                documentId: docId,
                result: result,
                score: result.score,
                aiModel: resolved.modelID
            )
            await loadHistory()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var coverLetterDocId: String {
        if !activeCompany.isEmpty {
            return "\(activeCompany)-\(activeRole)"
        }
        return "default"
    }

    func loadCachedScore() async {
        let docId = coverLetterDocId
        if let cached = await analysisStore.fetchLatest(type: "coverLetterScore", documentId: docId, as: CoverLetterScoreResult.self) {
            scoreResult = cached.result
        }
        await loadHistory()
    }

    private func loadHistory() async {
        let docId = coverLetterDocId
        analysisHistory = await analysisStore.fetchHistory(type: "coverLetterScore", documentId: docId)
        if let pair = await analysisStore.fetchLastTwo(type: "coverLetterScore", documentId: docId),
           let prev = pair.previous {
            previousScore = prev.score
        } else {
            previousScore = nil
        }
    }

    func saveToDocuments() async {
        guard !generatedText.isEmpty else { return }

        // Default file name based on company/role
        let baseName: String
        if !activeCompany.isEmpty && !activeRole.isEmpty {
            let safe = "\(activeCompany)-\(activeRole)".replacingOccurrences(of: " ", with: "-")
            baseName = "Cover-Letter-\(safe)"
        } else {
            baseName = "Cover-Letter-\(UUID().uuidString.prefix(8))"
        }

        let panel = NSSavePanel()
        panel.title = "Save Cover Letter"
        panel.nameFieldStringValue = baseName
        panel.allowedContentTypes = [.plainText, .pdf, .rtf]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let saveURL = panel.url else { return }

        let ext = saveURL.pathExtension.lowercased()

        do {
            if ext == "pdf" {
                // Render text to PDF
                let printInfo = NSPrintInfo()
                printInfo.paperSize = NSSize(width: 612, height: 792) // Letter
                printInfo.topMargin = 72
                printInfo.bottomMargin = 72
                printInfo.leftMargin = 72
                printInfo.rightMargin = 72

                let textView = NSTextView(frame: NSRect(
                    x: 0, y: 0,
                    width: printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin,
                    height: printInfo.paperSize.height - printInfo.topMargin - printInfo.bottomMargin
                ))
                textView.string = generatedText
                textView.font = NSFont.systemFont(ofSize: 12)

                let pdfData = textView.dataWithPDF(inside: textView.bounds)
                try pdfData.write(to: saveURL)
            } else if ext == "rtf" {
                let attrStr = NSAttributedString(
                    string: generatedText,
                    attributes: [.font: NSFont.systemFont(ofSize: 12)]
                )
                let rtfData = try attrStr.data(
                    from: NSRange(location: 0, length: attrStr.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
                try rtfData.write(to: saveURL)
            } else {
                try generatedText.write(to: saveURL, atomically: true, encoding: .utf8)
            }
        } catch {
            self.error = "Failed to save: \(error.localizedDescription)"
            return
        }

        // Also copy into app documents store for tracking
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let docsDir = appSupport.appendingPathComponent("Landit/documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)

        let internalURL = docsDir.appendingPathComponent(saveURL.lastPathComponent)
        if internalURL.path != saveURL.path {
            try? FileManager.default.removeItem(at: internalURL)
            try? FileManager.default.copyItem(at: saveURL, to: internalURL)
        }

        let doc = LanditDocument(
            id: UUID().uuidString,
            applicationId: jobSource == .pipeline ? selectedApp?.id ?? "" : "",
            docType: DocumentType.coverLetter.rawValue,
            filePath: internalURL.path,
            fileName: saveURL.lastPathComponent,
            createdAt: CachedFormatters.iso8601.string(from: Date())
        )
        let store = DocumentStore(database: database)
        do {
            try await store.save(doc)
        } catch {
            ToastManager.shared.show("Failed to save cover letter", style: .error)
            return
        }
        showSaved = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            showSaved = false
        }
    }

}
