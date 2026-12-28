import SwiftUI
import PDFKit
import UniformTypeIdentifiers

// MARK: - PDF Preview

struct PDFKitView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.backgroundColor = NSColor(Color.landitBg)
        pdfView.document = PDFDocument(url: url)
        return pdfView
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document?.documentURL != url {
            nsView.document = PDFDocument(url: url)
        }
    }
}

// MARK: - Resume Item (stored in documents table)

struct ResumeItem: Identifiable {
    let id: String
    let fileName: String
    let filePath: String
    let createdAt: String?
    var isActive: Bool
    let exists: Bool

    var url: URL { URL(fileURLWithPath: filePath) }
}

// MARK: - Resume ViewModel

@MainActor @Observable
final class ResumeViewModel {
    static let shared = ResumeViewModel()

    var resumes: [ResumeItem] = []
    var selectedResumeId: String?
    var resumeText: String = ""
    var isExtracting = false
    var showSaved = false
    var analysisResult: ResumeAnalysisResult?
    var fitResult: ResumeJobFitResult?
    var isAnalyzing = false
    var jobDescriptionForFit: String = ""
    var analysisError: String?
    var analysisHistory: [AnalysisRecord] = []
    var previousScore: Int?

    var selectedResume: ResumeItem? {
        resumes.first { $0.id == selectedResumeId }
    }

    var hasResume: Bool { selectedResume?.exists == true }
    var resumeURL: URL? { selectedResume?.url }
    var fileName: String { selectedResume?.fileName ?? "" }

    private let docStore = DocumentStore(database: AppDatabase.shared)

    func load() async {
        // Load all resume documents
        let docs = (try? await docStore.fetchAll()) ?? []
        let resumeDocs = docs.filter { $0.docType == DocumentType.resume.rawValue }

        // Get active resume from profile
        let profileStore = ProfileStore(database: AppDatabase.shared)
        let profile = try? await profileStore.fetch()
        let activePath = profile?.resumePath ?? ""

        resumes = resumeDocs.map { doc in
            ResumeItem(
                id: doc.id,
                fileName: doc.fileName,
                filePath: doc.filePath,
                createdAt: doc.createdAt,
                isActive: doc.filePath == activePath,
                exists: FileManager.default.fileExists(atPath: doc.filePath)
            )
        }

        // Also check if there's a legacy resume in profile that's not in documents
        if !activePath.isEmpty && !resumes.contains(where: { $0.filePath == activePath }) {
            let legacyName = URL(fileURLWithPath: activePath).lastPathComponent
            let legacyId = "legacy-\(legacyName.hashValue)"
            let item = ResumeItem(
                id: legacyId,
                fileName: legacyName,
                filePath: activePath,
                createdAt: nil,
                isActive: true,
                exists: FileManager.default.fileExists(atPath: activePath)
            )
            resumes.insert(item, at: 0)
            // Migrate legacy resume into documents table
            let doc = LanditDocument(
                id: legacyId,
                applicationId: "",
                docType: DocumentType.resume.rawValue,
                filePath: activePath,
                fileName: legacyName,
                createdAt: CachedFormatters.iso8601.string(from: Date())
            )
            do {
                try await docStore.save(doc)
            } catch {
                ToastManager.shared.show("Failed to save document", style: .error)
            }
        }

        // Select the active resume, or first one
        if let active = resumes.first(where: { $0.isActive }) {
            selectedResumeId = active.id
        } else if let first = resumes.first {
            selectedResumeId = first.id
        }

        // Load text for selected resume
        if let profile, !profile.resumeText.isEmpty, selectedResume?.isActive == true {
            resumeText = profile.resumeText
        } else if let selected = selectedResume, selected.exists {
            await extractText(from: selected.url, save: false)
        }

        // Restore cached analysis from DB
        await loadCachedAnalysis()
    }

    func importResume() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .plainText, .rtf]
        panel.allowsMultipleSelection = true
        panel.message = "Select resume files"

        guard panel.runModal() == .OK else { return }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let resumeDir = appSupport.appendingPathComponent("Landit/resumes", isDirectory: true)
        try? FileManager.default.createDirectory(at: resumeDir, withIntermediateDirectories: true)

        Task {
            var lastId: String?
            for sourceURL in panel.urls {
                let accessed = sourceURL.startAccessingSecurityScopedResource()
                defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

                // Keep each imported resume on its own path. Reusing a path
                // would let deleting an older row remove a newer resume.
                let proposedURL = resumeDir.appendingPathComponent(sourceURL.lastPathComponent)
                let destURL = FileManager.default.fileExists(atPath: proposedURL.path)
                    ? resumeDir.appendingPathComponent("\(UUID().uuidString)-\(sourceURL.lastPathComponent)")
                    : proposedURL

                let replacement: AtomicFileReplacement
                do {
                    replacement = try AtomicFileReplacement(sourceURL: sourceURL, destinationURL: destURL)
                    try replacement.install()
                } catch {
                    ToastManager.shared.show("Couldn't import \(sourceURL.lastPathComponent)", style: .error)
                    continue
                }

                let docId = UUID().uuidString
                let doc = LanditDocument(
                    id: docId,
                    applicationId: "",
                    docType: DocumentType.resume.rawValue,
                    filePath: destURL.path,
                    fileName: sourceURL.lastPathComponent,
                    createdAt: CachedFormatters.iso8601.string(from: Date())
                )
                do {
                    try await docStore.save(doc)
                    replacement.finalize()
                    lastId = docId
                } catch {
                    do {
                        try replacement.rollback()
                    } catch {
                        print("[Resume] Failed to roll back: code \((error as NSError).code)")
                    }
                    print("[Resume] DB save failed: code \((error as NSError).code)")
                }
            }

            await load()

            // Select the last imported resume and set as active
            if let id = lastId {
                selectedResumeId = id
                if let selected = selectedResume, selected.exists {
                    await extractText(from: selected.url, save: true)
                    await setAsActive()
                }
            }
        }
    }

    func selectResume(_ id: String) async {
        selectedResumeId = id
        analysisResult = nil
        fitResult = nil
        analysisError = nil
        previousScore = nil

        if let selected = selectedResume, selected.exists {
            await extractText(from: selected.url, save: false)
        }

        // Restore cached analysis from DB
        await loadCachedAnalysis()
    }

    private let analysisStore = AnalysisStore()

    func loadCachedAnalysis() async {
        guard let resumeId = selectedResumeId else { return }

        // Load resume analysis
        if let cached = await analysisStore.fetchLatest(type: "resume", documentId: resumeId, as: ResumeAnalysisResult.self) {
            analysisResult = cached.result
        }

        // Load fit analysis
        if let cached = await analysisStore.fetchLatest(type: "resumeFit", documentId: resumeId, as: ResumeJobFitResult.self) {
            fitResult = cached.result
        }

        // Load history for delta display
        await loadHistory()
    }

    private func loadHistory() async {
        guard let resumeId = selectedResumeId else { return }
        analysisHistory = await analysisStore.fetchHistory(type: "resume", documentId: resumeId)
        if let pair = await analysisStore.fetchLastTwo(type: "resume", documentId: resumeId),
           let prev = pair.previous {
            previousScore = prev.score
        } else {
            previousScore = nil
        }
    }

    func setAsActive() async {
        guard let selected = selectedResume else { return }
        let profileStore = ProfileStore(database: AppDatabase.shared)
        if var profile = try? await profileStore.fetch() {
            profile.resumePath = selected.filePath
            profile.resumeText = resumeText
            do {
                try await profileStore.save(profile)
            } catch {
                ToastManager.shared.show("Failed to update profile", style: .error)
            }
        }
        // Update active flags
        for i in resumes.indices {
            resumes[i].isActive = (resumes[i].id == selected.id)
        }
        showSaved = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            showSaved = false
        }
    }

    func deleteResume(_ id: String) async {
        guard let resume = resumes.first(where: { $0.id == id }) else { return }
        do {
            try await docStore.delete(id: id)
        } catch {
            ToastManager.shared.show("Failed to delete document", style: .error)
            return
        }
        // The database row is authoritative. Only remove the file after the
        // row is gone, and never remove a path still referenced by another row.
        let stillReferenced = resumes.contains {
            $0.id != id && $0.filePath == resume.filePath
        }
        if !stillReferenced {
            try? FileManager.default.removeItem(atPath: resume.filePath)
        }

        // Clean up analysis records for this resume
        try? await analysisStore.deleteAll(documentId: id)

        // If deleting active, clear profile
        if resume.isActive {
            let profileStore = ProfileStore(database: AppDatabase.shared)
            if var profile = try? await profileStore.fetch() {
                profile.resumePath = ""
                profile.resumeText = ""
                do {
                    try await profileStore.save(profile)
                } catch {
                    ToastManager.shared.show("Failed to update profile", style: .error)
                }
            }
        }

        await load()
    }

    func extractText(from url: URL, save: Bool) async {
        isExtracting = true
        defer { isExtracting = false }

        if url.pathExtension.lowercased() == "pdf" {
            if let doc = PDFDocument(url: url) {
                var text = ""
                for i in 0..<doc.pageCount {
                    if let page = doc.page(at: i), let pageText = page.string {
                        text += pageText + "\n"
                    }
                }
                resumeText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else {
            if let data = try? Data(contentsOf: url) {
                if let attrStr = try? NSAttributedString(data: data, options: [:], documentAttributes: nil) {
                    resumeText = attrStr.string
                } else if let str = String(data: data, encoding: .utf8) {
                    resumeText = str
                }
            }
        }

        if save {
            await saveText()
        }
    }

    func saveText() async {
        let profileStore = ProfileStore(database: AppDatabase.shared)
        if var profile = try? await profileStore.fetch() {
            if selectedResume?.isActive == true {
                profile.resumeText = resumeText
                do {
                    try await profileStore.save(profile)
                } catch {
                    ToastManager.shared.show("Failed to save document", style: .error)
                }
            }
            showSaved = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                showSaved = false
            }
        }
    }

    func analyzeResume() async {
        guard !resumeText.isEmpty else { return }
        isAnalyzing = true
        analysisError = nil
        defer { isAnalyzing = false }

        guard let resolved = AIClientFactory.client(for: .resumeAnalysis) else {
            analysisError = "Choose a local model or cloud provider in Settings → AI."
            return
        }

        let analyzer = ResumeAnalyzer(aiClient: resolved.client, modelID: resolved.modelID)
        do {
            let result = try await analyzer.analyzeResume(text: resumeText)
            analysisResult = result

            // Persist to DB
            if let resumeId = selectedResumeId {
                try? await analysisStore.save(
                    type: "resume",
                    documentId: resumeId,
                    result: result,
                    score: result.score,
                    aiModel: resolved.modelID
                )
                await loadHistory()
            }
        } catch {
            analysisError = error.localizedDescription
        }
    }

    func compareToJob() async {
        guard !resumeText.isEmpty, !jobDescriptionForFit.isEmpty else { return }
        isAnalyzing = true
        analysisError = nil
        defer { isAnalyzing = false }

        guard let resolved = AIClientFactory.client(for: .resumeAnalysis) else {
            analysisError = "Choose a local model or cloud provider in Settings → AI."
            return
        }

        let analyzer = ResumeAnalyzer(aiClient: resolved.client, modelID: resolved.modelID)
        do {
            let result = try await analyzer.compareToJob(resumeText: resumeText, jobDescription: jobDescriptionForFit)
            fitResult = result

            // Persist to DB
            if let resumeId = selectedResumeId {
                try? await analysisStore.save(
                    type: "resumeFit",
                    documentId: resumeId,
                    result: result,
                    score: result.fitScore,
                    aiModel: resolved.modelID
                )
            }
        } catch {
            analysisError = error.localizedDescription
        }
    }
}

// MARK: - Resume View

struct ResumeView: View {
    private var viewModel: ResumeViewModel { ResumeViewModel.shared }
    @State private var selectedTab: ResumeTab = .preview

    enum ResumeTab: String, CaseIterable {
        case preview = "Preview"
        case text = "Extracted Text"
        case analysis = "AI Analysis"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                AISectionHeader(
                    title: "Resumes",
                    tagline: "AI extracts, scores, and rewrites your resume",
                    icon: "doc.text.magnifyingglass",
                    tint: .landitBlue
                )
                Spacer(minLength: LanditSpacing.md)

                if viewModel.showSaved {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.landitGreen)
                        Text("Saved")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitGreen)
                    }
                    .transition(.opacity)
                }

                if viewModel.isExtracting {
                    HStack(spacing: LanditSpacing.xs) {
                        ProgressView().controlSize(.small)
                        Text("Extracting text...")
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                }

                Button {
                    viewModel.importResume()
                } label: {
                    Label("Add Resume", systemImage: "doc.badge.plus")
                }
                .buttonStyle(LanditPrimaryButtonStyle())
            }
            .padding(LanditSpacing.lg)

            Divider().background(Color.landitBorder)

            if viewModel.resumes.isEmpty {
                resumeDropZone
            } else {
                HStack(spacing: 0) {
                    // Resume list sidebar
                    resumeList
                        .frame(width: 220)

                    Divider().background(Color.landitBorder)

                    // Detail area for selected resume
                    if viewModel.hasResume {
                        resumeDetail
                    } else if viewModel.selectedResume != nil {
                        VStack(spacing: LanditSpacing.md) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 32))
                                .foregroundStyle(Color.landitYellow)
                            Text("File not found")
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: LanditSpacing.md) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 32))
                                .foregroundStyle(Color.landitTextTertiary)
                            Text("Select a resume")
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .background(Color.landitBg)
        .task { await viewModel.load() }
    }

    // MARK: - Resume List (left sidebar)

    private var resumeList: some View {
        ScrollView {
            VStack(spacing: LanditSpacing.xs) {
                ForEach(viewModel.resumes) { resume in
                    resumeRow(resume)
                }
            }
            .padding(LanditSpacing.sm)
        }
        .background(Color.landitBg.opacity(0.5))
    }

    private func resumeRow(_ resume: ResumeItem) -> some View {
        let isSelected = resume.id == viewModel.selectedResumeId

        return Button {
            Task { await viewModel.selectResume(resume.id) }
        } label: {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: resume.url.pathExtension.lowercased() == "pdf" ? "doc.richtext" : "doc.text")
                    .font(.system(size: 16))
                    .foregroundStyle(resume.isActive ? Color.landitGreen : Color.landitBlue)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(resume.fileName)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(Color.landitTextPrimary)
                            .lineLimit(1)
                        if resume.isActive {
                            Text("Active")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.landitGreen)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.landitGreen.opacity(0.15))
                                .cornerRadius(3)
                        }
                    }
                    if let date = resume.createdAt {
                        Text(String(date.prefix(10)))
                            .font(.system(size: 10))
                            .foregroundStyle(Color.landitTextTertiary)
                    }
                }

                Spacer()

                if !resume.exists {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.landitYellow)
                }
            }
            .padding(LanditSpacing.sm)
            .background(isSelected ? Color.landitBlue.opacity(0.1) : Color.clear)
            .cornerRadius(LanditRadius.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !resume.isActive {
                Button("Set as Active Resume") {
                    Task {
                        await viewModel.selectResume(resume.id)
                        await viewModel.setAsActive()
                    }
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                Task { await viewModel.deleteResume(resume.id) }
            }
        }
    }

    // MARK: - Resume Detail (right area)

    private var resumeDetail: some View {
        VStack(spacing: 0) {
            // Tab picker + actions
            HStack(spacing: 0) {
                ForEach(ResumeTab.allCases, id: \.rawValue) { tab in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .regular))
                            .foregroundStyle(selectedTab == tab ? Color.landitBlue : Color.landitTextSecondary)
                            .padding(.horizontal, LanditSpacing.lg)
                            .padding(.vertical, LanditSpacing.sm)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()

                if viewModel.selectedResume?.isActive != true {
                    Button {
                        Task { await viewModel.setAsActive() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle")
                            Text("Set Active")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitGreen)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .padding(.trailing, LanditSpacing.sm)
                    .help("Active resume is used for scoring, cover letters, and interview prep")
                }

                Button {
                    if let id = viewModel.selectedResumeId {
                        Task { await viewModel.deleteResume(id) }
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitRed)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())

                let wordCount = viewModel.resumeText.split(separator: " ").count
                Text("\(wordCount) words")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
                    .padding(.trailing, LanditSpacing.lg)
                    .padding(.leading, LanditSpacing.sm)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            Divider().background(Color.landitBorder)

            switch selectedTab {
            case .preview:
                if let url = viewModel.resumeURL, url.pathExtension.lowercased() == "pdf" {
                    PDFKitView(url: url)
                } else {
                    ScrollView {
                        Text(viewModel.resumeText)
                            .font(.landitBody)
                            .foregroundStyle(Color.landitTextPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(LanditSpacing.xl)
                    }
                }

            case .text:
                TextEditor(text: Binding(get: { viewModel.resumeText }, set: { viewModel.resumeText = $0 }))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Color.landitTextPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(LanditSpacing.lg)

                HStack {
                    Spacer()
                    Button("Save Text Changes") {
                        Task { await viewModel.saveText() }
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                    .padding(LanditSpacing.lg)
                }

            case .analysis:
                resumeAnalysisContent
            }
        }
    }

    // MARK: - AI Analysis Tab

    @ViewBuilder
    private var resumeAnalysisContent: some View {
        if viewModel.isAnalyzing {
            AIAnalyzingView(analysisType: "resume")
        } else {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                HStack(spacing: LanditSpacing.sm) {
                    Button {
                        Task { await viewModel.analyzeResume() }
                    } label: {
                        HStack(spacing: LanditSpacing.xs) {
                            Image(systemName: "sparkles")
                            Text(viewModel.analysisResult == nil ? "Run AI Analysis" : "Re-analyze")
                        }
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                    .disabled(viewModel.resumeText.isEmpty)

                    AIModelPicker(feature: .resumeAnalysis)

                    Spacer()

                    // Version history indicator
                    if !viewModel.analysisHistory.isEmpty {
                        HStack(spacing: LanditSpacing.xs) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 11))
                            Text("V\(viewModel.analysisHistory.first?.version ?? 1)")
                                .font(.system(size: 11, weight: .semibold))
                            if let prev = viewModel.previousScore, let current = viewModel.analysisResult?.score {
                                let delta = current - prev
                                Text(delta >= 0 ? "+\(delta)" : "\(delta)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(delta >= 0 ? Color.landitGreen : Color.landitRed)
                            }
                        }
                        .foregroundStyle(Color.landitTextTertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.landitCard)
                        .cornerRadius(6)
                    }

                    if let error = viewModel.analysisError {
                        Text(error)
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitRed)
                    }
                }

                if let result = viewModel.analysisResult {
                    HStack(spacing: LanditSpacing.lg) {
                        VStack(spacing: LanditSpacing.xs) {
                            Text("\(result.score)")
                                .font(.system(size: 48, weight: .bold, design: .rounded))
                                .foregroundStyle(scoreColor(result.score))
                            Text("Resume Score")
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                        .frame(width: 120)
                        .padding(LanditSpacing.lg)
                        .landitCard()

                        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                            Text("Summary")
                                .font(.landitSectionHeader)
                                .foregroundStyle(Color.landitTextPrimary)
                            Text(result.summary)
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextSecondary)
                            Text("ATS Compatibility")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.landitTextPrimary)
                                .padding(.top, LanditSpacing.xs)
                            Text(result.atsCompatibility)
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(LanditSpacing.lg)
                        .landitCard()
                    }

                    HStack(alignment: .top, spacing: LanditSpacing.lg) {
                        analysisListSection(title: "Strengths", items: result.strengths, icon: "checkmark.circle.fill", color: .landitGreen)
                        analysisListSection(title: "Weaknesses", items: result.weaknesses, icon: "exclamationmark.triangle.fill", color: .landitYellow)
                    }

                    if !result.missingKeywords.isEmpty {
                        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                            Text("Missing Keywords")
                                .font(.landitSectionHeader)
                                .foregroundStyle(Color.landitTextPrimary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: LanditSpacing.xs)], alignment: .leading, spacing: LanditSpacing.xs) {
                                ForEach(result.missingKeywords, id: \.self) { keyword in
                                    Text(keyword)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Color.landitRed)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.landitRed.opacity(0.1))
                                        .cornerRadius(4)
                                }
                            }
                        }
                        .padding(LanditSpacing.lg)
                        .landitCard()
                    }

                    analysisListSection(title: "Suggestions", items: result.suggestions, icon: "lightbulb.fill", color: .landitBlue)
                }

                Divider().background(Color.landitBorder).padding(.vertical, LanditSpacing.sm)

                // Job Fit Comparison
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    Text("Compare to Job Description")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    TextEditor(text: Binding(get: { viewModel.jobDescriptionForFit }, set: { viewModel.jobDescriptionForFit = $0 }))
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                        .scrollContentBackground(.hidden)
                        .padding(LanditSpacing.sm)
                        .background(Color.landitInput)
                        .cornerRadius(LanditRadius.md)
                        .frame(height: 100)

                    HStack(spacing: LanditSpacing.sm) {
                        Button {
                            Task { await viewModel.compareToJob() }
                        } label: {
                            HStack(spacing: LanditSpacing.xs) {
                                if viewModel.isAnalyzing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.left.arrow.right")
                                }
                                Text("Compare Fit")
                            }
                        }
                        .buttonStyle(LanditSecondaryButtonStyle())
                        .disabled(viewModel.isAnalyzing || viewModel.jobDescriptionForFit.isEmpty)

                        AIModelPicker(feature: .resumeAnalysis)
                    }

                    if let fit = viewModel.fitResult {
                        HStack(spacing: LanditSpacing.lg) {
                            VStack(spacing: LanditSpacing.xs) {
                                Text("\(fit.fitScore)")
                                    .font(.system(size: 36, weight: .bold, design: .rounded))
                                    .foregroundStyle(scoreColor(fit.fitScore))
                                Text("Fit Score")
                                    .font(.landitCaption)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            .frame(width: 100)
                            .padding(LanditSpacing.lg)
                            .landitCard()

                            VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                                Text(fit.tailoredSummary)
                                    .font(.landitBody)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(LanditSpacing.lg)
                            .landitCard()
                        }

                        HStack(alignment: .top, spacing: LanditSpacing.lg) {
                            analysisListSection(title: "Matching Skills", items: fit.matchingSkills, icon: "checkmark.circle.fill", color: .landitGreen)
                            analysisListSection(title: "Missing Skills", items: fit.missingSkills, icon: "xmark.circle.fill", color: .landitRed)
                        }

                        analysisListSection(title: "Suggestions", items: fit.suggestions, icon: "lightbulb.fill", color: .landitBlue)
                    }
                }
            }
            .padding(LanditSpacing.xl)
        }
        } // else (not analyzing)
    }

    private func analysisListSection(title: String, items: [String], icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            Text(title)
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: LanditSpacing.sm) {
                    Image(systemName: icon)
                        .font(.system(size: 12))
                        .foregroundStyle(color)
                        .frame(width: 16)
                    Text(item)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LanditSpacing.lg)
        .landitCard()
    }

    private func scoreColor(_ score: Int) -> Color {
        if score >= 80 { return Color.landitGreen }
        if score >= 60 { return Color.landitYellow }
        return Color.landitRed
    }

    // MARK: - Empty State

    private var resumeDropZone: some View {
        VStack(spacing: LanditSpacing.xl) {
            Spacer()

            VStack(spacing: LanditSpacing.lg) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.landitBlue.opacity(0.6))

                VStack(spacing: LanditSpacing.xs) {
                    Text("Import Your Resumes")
                        .font(.landitSectionHeader)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("PDF, TXT, or RTF — add multiple versions for different roles. Text is extracted automatically for AI features.")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                }

                Button {
                    viewModel.importResume()
                } label: {
                    Label("Choose Files", systemImage: "folder")
                }
                .buttonStyle(LanditPrimaryButtonStyle())

                Text("Your active resume powers job scoring, cover letter generation, and interview prep")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 350)
            }
            .padding(LanditSpacing.xxl)
            .landitCard()

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(LanditSpacing.xl)
    }
}
