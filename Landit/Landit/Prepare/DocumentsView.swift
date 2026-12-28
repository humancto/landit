import SwiftUI
import QuickLook
import UniformTypeIdentifiers

/// A staged file replacement that never removes the destination before the
/// replacement is known to be valid. The old contents are copied to a private
/// backup so callers can roll the filesystem change back when the database
/// write fails.
final class AtomicFileReplacement {
    private let fileManager: FileManager
    private let destinationURL: URL
    private var stagedURL: URL?
    private var backupURL: URL?
    private var didInstall = false

    init(sourceURL: URL, destinationURL: URL, fileManager: FileManager = .default) throws {
        self.fileManager = fileManager
        self.destinationURL = destinationURL

        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: sourceURL.path])
        }

        let directoryURL = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let stagedURL = directoryURL.appendingPathComponent(
            ".\(destinationURL.lastPathComponent).staged-\(UUID().uuidString)",
            isDirectory: false
        )
        do {
            try fileManager.copyItem(at: sourceURL, to: stagedURL)
            self.stagedURL = stagedURL
        } catch {
            try? fileManager.removeItem(at: stagedURL)
            throw error
        }
    }

    /// Installs the staged contents using an atomic same-volume replace.
    /// Existing contents are backed up before this call so rollback remains
    /// possible if the following database operation fails.
    func install() throws {
        guard let stagedURL else { return }

        if fileManager.fileExists(atPath: destinationURL.path) {
            let backupURL = destinationURL.deletingLastPathComponent().appendingPathComponent(
                ".\(destinationURL.lastPathComponent).backup-\(UUID().uuidString)",
                isDirectory: false
            )
            do {
                // Copy, rather than move, keeps the destination untouched if
                // backup creation fails.
                try fileManager.copyItem(at: destinationURL, to: backupURL)
                self.backupURL = backupURL
                _ = try fileManager.replaceItemAt(
                    destinationURL,
                    withItemAt: stagedURL,
                    backupItemName: nil,
                    options: []
                )
            } catch {
                try? fileManager.removeItem(at: backupURL)
                self.backupURL = nil
                throw error
            }
        } else {
            try fileManager.moveItem(at: stagedURL, to: destinationURL)
        }

        self.stagedURL = nil
        self.didInstall = true
    }

    /// Restores the previous destination contents after a failed database
    /// operation. If there was no previous file, the newly installed file is
    /// removed because it has no authoritative database row.
    func rollback() throws {
        guard didInstall else {
            cleanupStagedFile()
            return
        }

        if let backupURL {
            _ = try fileManager.replaceItemAt(
                destinationURL,
                withItemAt: backupURL,
                backupItemName: nil,
                options: []
            )
            self.backupURL = nil
        } else if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        self.didInstall = false
        cleanupStagedFile()
    }

    /// Completes the replacement after the database row has been committed.
    func finalize() {
        cleanupStagedFile()
        if let backupURL {
            try? fileManager.removeItem(at: backupURL)
            self.backupURL = nil
        }
    }

    deinit {
        cleanupStagedFile()
        // A backup is intentionally not deleted here: if rollback itself
        // failed, retaining it is the only recoverable copy of the old file.
    }

    private func cleanupStagedFile() {
        if let stagedURL {
            try? fileManager.removeItem(at: stagedURL)
            self.stagedURL = nil
        }
    }
}

@MainActor @Observable
final class DocumentsViewModel {
    var documents: [LanditDocument] = []
    var isLoading = false
    var filterType: DocumentType?
    var fileExistsCache: [String: Bool] = [:]

    private let store = DocumentStore(database: AppDatabase.shared)

    func doesFileExist(_ doc: LanditDocument) -> Bool {
        fileExistsCache[doc.id] ?? false
    }

    var filteredDocuments: [LanditDocument] {
        guard let filterType else { return documents }
        return documents.filter { $0.docType == filterType.rawValue }
    }

    func load() async {
        isLoading = true
        do {
            documents = try await store.fetchAll()
        } catch {
            ToastManager.shared.show("Couldn't load documents", style: .error)
        }
        // Cache file existence so view body doesn't hit disk
        var cache: [String: Bool] = [:]
        for doc in documents {
            cache[doc.id] = FileManager.default.fileExists(atPath: doc.filePath)
        }
        fileExistsCache = cache
        isLoading = false
    }

    func importDocument(type: DocumentType) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .plainText, .rtf, .rtfd]
        panel.allowsMultipleSelection = true
        panel.message = "Select \(type.displayName) files to import"

        guard panel.runModal() == .OK else { return }

        // Use the same Application Support directory as the database (sandbox-safe)
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let docsDir = appSupport.appendingPathComponent("Landit/documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)

        let urls = panel.urls
        Task {
            for sourceURL in urls {
                // Security-scoped access for sandboxed apps
                let accessed = sourceURL.startAccessingSecurityScopedResource()
                defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

                // Never reuse an existing path: multiple document rows must
                // not share a file that deleting one row could remove.
                let proposedURL = docsDir.appendingPathComponent(sourceURL.lastPathComponent)
                let destURL = FileManager.default.fileExists(atPath: proposedURL.path)
                    ? docsDir.appendingPathComponent("\(UUID().uuidString)-\(sourceURL.lastPathComponent)")
                    : proposedURL

                let replacement: AtomicFileReplacement
                do {
                    replacement = try AtomicFileReplacement(sourceURL: sourceURL, destinationURL: destURL)
                    try replacement.install()
                } catch {
                    print("[Documents] Failed to copy: code \((error as NSError).code)")
                    continue
                }

                let doc = LanditDocument(
                    id: UUID().uuidString,
                    applicationId: "",
                    docType: type.rawValue,
                    filePath: destURL.path,
                    fileName: sourceURL.lastPathComponent,
                    createdAt: CachedFormatters.iso8601.string(from: Date())
                )
                do {
                    try await store.save(doc)
                    replacement.finalize()
                } catch {
                    do {
                        try replacement.rollback()
                    } catch {
                        print("[Documents] Failed to roll back: code \((error as NSError).code)")
                    }
                    print("[Documents] DB save failed: code \((error as NSError).code)")
                }
            }
            await load()
        }
    }

    func delete(_ doc: LanditDocument) async {
        // Delete DB record first — it's the source of truth.
        // File on disk is secondary; if it's already gone that's fine.
        do {
            try await store.delete(id: doc.id)
        } catch {
            print("[Documents] DB delete failed: code \((error as NSError).code)")
            return // Don't remove file if DB delete failed
        }
        // Clean up file — ignore errors (file may already be gone)
        try? FileManager.default.removeItem(atPath: doc.filePath)
        await load()
    }

    func openInFinder(_ doc: LanditDocument) {
        let url = URL(fileURLWithPath: doc.filePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openFile(_ doc: LanditDocument) {
        let url = URL(fileURLWithPath: doc.filePath)
        NSWorkspace.shared.open(url)
    }
}

struct DocumentsView: View {
    @State private var viewModel = DocumentsViewModel()
    @State private var showImportType = false
    @State private var previewDoc: LanditDocument?
    @State private var showCoverLetterGenerator = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Documents")
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)
                Spacer()

                Text("\(viewModel.documents.count) files")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)

                // Filter
                Menu {
                    Button("All Types") { viewModel.filterType = nil }
                    Divider()
                    ForEach(DocumentType.allCases, id: \.rawValue) { type in
                        Button {
                            viewModel.filterType = type
                        } label: {
                            Label(type.displayName, systemImage: type.icon)
                        }
                    }
                } label: {
                    HStack(spacing: LanditSpacing.xs) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                        Text(viewModel.filterType?.displayName ?? "All")
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Color.landitTextSecondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 120)

                Button {
                    showCoverLetterGenerator = true
                } label: {
                    Label("Cover Letter", systemImage: "sparkles")
                }
                .buttonStyle(LanditSecondaryButtonStyle())

                // Import button
                Menu {
                    ForEach(DocumentType.allCases, id: \.rawValue) { type in
                        Button {
                            viewModel.importDocument(type: type)
                        } label: {
                            Label(type.displayName, systemImage: type.icon)
                        }
                    }
                } label: {
                    Label("Import", systemImage: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, LanditSpacing.lg)
                        .padding(.vertical, LanditSpacing.sm)
                        .background(Color.landitBlue)
                        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.md))
                }
                .menuStyle(.borderlessButton)
            }
            .padding(LanditSpacing.lg)

            Divider().background(Color.landitBorder)

            if viewModel.filteredDocuments.isEmpty {
                if viewModel.documents.isEmpty {
                    emptyState
                } else {
                    EmptyState(
                        icon: "line.3.horizontal.decrease",
                        title: "No Matches",
                        message: "No documents match the selected filter.",
                        action: { viewModel.filterType = nil },
                        actionLabel: "Show All Types"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                HStack(spacing: 0) {
                    documentGrid
                    if let doc = previewDoc {
                        Divider().background(Color.landitBorder)
                        documentPreviewPanel(doc)
                            .frame(minWidth: 360, idealWidth: 420)
                            .transition(.move(edge: .trailing))
                    }
                }
            }
        }
        .background(Color.landitBg)
        .task { await viewModel.load() }
        .sheet(isPresented: $showCoverLetterGenerator) {
            Task { await viewModel.load() }
        } content: {
            CoverLetterView(isSheet: true)
        }
    }

    private var documentGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: LanditSpacing.lg)], spacing: LanditSpacing.lg) {
                ForEach(viewModel.filteredDocuments) { doc in
                    documentCard(doc)
                }
            }
            .padding(LanditSpacing.lg)
        }
    }

    private func documentCard(_ doc: LanditDocument) -> some View {
        let docType = DocumentType(rawValue: doc.docType) ?? .other
        let fileExists = viewModel.doesFileExist(doc)
        let isSelected = previewDoc?.id == doc.id

        return VStack(alignment: .leading, spacing: LanditSpacing.md) {
            HStack {
                Image(systemName: docType.icon)
                    .font(.system(size: 20))
                    .foregroundStyle(colorForDocType(docType))
                Spacer()
                if !fileExists {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitYellow)
                        .help("File not found")
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(doc.fileName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.landitTextPrimary)
                    .lineLimit(2)
                Text(docType.displayName)
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
                if let date = doc.createdAt {
                    Text(String(date.prefix(10)))
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
            }

            HStack(spacing: LanditSpacing.sm) {
                if fileExists {
                    Button {
                        viewModel.openFile(doc)
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(LanditGhostButtonStyle())
                    .help("Open in external app")

                    Button {
                        viewModel.openInFinder(doc)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(LanditGhostButtonStyle())
                    .help("Reveal in Finder")
                }

                Spacer()

                Button {
                    Task { await viewModel.delete(doc) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.landitRed)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .landitCard(padding: LanditSpacing.md)
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(isSelected ? Color.landitBlue : Color.clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if fileExists {
                withAnimation(.easeInOut(duration: 0.2)) {
                    previewDoc = isSelected ? nil : doc
                }
            }
        }
    }

    private func documentPreviewPanel(_ doc: LanditDocument) -> some View {
        let url = URL(fileURLWithPath: doc.filePath)
        let ext = url.pathExtension.lowercased()

        return VStack(spacing: 0) {
            // Preview header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(doc.fileName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.landitTextPrimary)
                        .lineLimit(1)
                    let docType = DocumentType(rawValue: doc.docType) ?? .other
                    Text(docType.displayName)
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()
                Button {
                    viewModel.openFile(doc)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.forward.square")
                        Text("Open")
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(LanditSecondaryButtonStyle())

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        previewDoc = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitTextSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(LanditSpacing.md)

            Divider().background(Color.landitBorder)

            // Preview content
            if ext == "pdf" {
                PDFKitView(url: url)
            } else if ext == "txt" || ext == "rtf" || ext == "rtfd" {
                ScrollView {
                    if let data = try? Data(contentsOf: url) {
                        let text: String = {
                            if let attrStr = try? NSAttributedString(data: data, options: [:], documentAttributes: nil) {
                                return attrStr.string
                            }
                            return String(data: data, encoding: .utf8) ?? "Unable to read file"
                        }()
                        Text(text)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.landitTextPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(LanditSpacing.lg)
                    } else {
                        Text("Unable to read file")
                            .font(.landitBody)
                            .foregroundStyle(Color.landitTextTertiary)
                            .padding(LanditSpacing.lg)
                    }
                }
            } else {
                VStack(spacing: LanditSpacing.md) {
                    Image(systemName: "doc")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.landitTextTertiary)
                    Text("Preview not available for this file type")
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                    Button {
                        viewModel.openFile(doc)
                    } label: {
                        Text("Open in Default App")
                    }
                    .buttonStyle(LanditPrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.landitBg)
    }

    private func colorForDocType(_ type: DocumentType) -> Color {
        switch type {
        case .coverLetter: return .landitBlue
        case .offerLetter: return .landitGreen
        case .contract: return .landitPurple
        case .resume: return .landitOrange
        case .reference: return .landitYellow
        case .other: return .landitTextSecondary
        }
    }

    private var emptyState: some View {
        IllustratedEmptyState(
            mascot: CatMascot(size: 120),
            title: "No Documents Yet",
            message: "Import cover letters, offer letters, contracts, and other job search documents.",
            action: { viewModel.importDocument(type: .other) },
            actionLabel: "Import Document"
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
