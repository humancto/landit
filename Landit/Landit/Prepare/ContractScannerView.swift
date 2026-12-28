import SwiftUI
import PDFKit
import UniformTypeIdentifiers

@MainActor @Observable
final class ContractScannerViewModel {
    static let shared = ContractScannerViewModel()

    var contractText: String = ""
    var fileName: String = ""
    var analysisResult: ContractAnalysisResult?
    var isAnalyzing = false
    var error: String?

    private let analysisStore = AnalysisStore()

    func importContract() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .plainText, .rtf]
        panel.allowsMultipleSelection = false
        panel.message = "Select a contract or NDA to scan"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        fileName = url.lastPathComponent

        if url.pathExtension.lowercased() == "pdf" {
            if let doc = PDFDocument(url: url) {
                var text = ""
                for i in 0..<doc.pageCount {
                    if let page = doc.page(at: i), let pageText = page.string {
                        text += pageText + "\n"
                    }
                }
                contractText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else {
            if let data = try? Data(contentsOf: url) {
                if let attrStr = try? NSAttributedString(data: data, options: [:], documentAttributes: nil) {
                    contractText = attrStr.string
                } else if let str = String(data: data, encoding: .utf8) {
                    contractText = str
                }
            }
        }
    }

    func analyze() async {
        guard !contractText.isEmpty else { return }
        isAnalyzing = true
        error = nil
        defer { isAnalyzing = false }

        // Contract review is reasoning-heavy → routed via AIFeature.contractAnalysis
        // (smart tier). The router picks the user's chosen smart-tier provider
        // and model from Settings; no hardcoded provider list here.
        guard let resolved = AIClientFactory.client(for: .contractAnalysis) else {
            error = "Choose a local model or cloud provider in Settings → AI."
            return
        }

        let analyzer = ContractAnalyzer(aiClient: resolved.client, modelID: resolved.modelID)
        do {
            let result = try await analyzer.analyze(contractText: contractText)
            analysisResult = result

            // Persist to DB using fileName as document identifier
            try? await analysisStore.save(
                type: "contract",
                documentId: fileName,
                result: result,
                score: nil,
                aiModel: resolved.modelID
            )
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Restore cached analysis for the current file
    func loadCached() async {
        guard !fileName.isEmpty else { return }
        if let cached = await analysisStore.fetchLatest(type: "contract", documentId: fileName, as: ContractAnalysisResult.self) {
            analysisResult = cached.result
        }
    }
}

struct ContractScannerView: View {
    private var viewModel: ContractScannerViewModel { ContractScannerViewModel.shared }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Contract Scanner")
                        .font(.landitPageTitle)
                        .foregroundStyle(Color.landitTextPrimary)
                    Text("AI-powered analysis of contracts, NDAs, and legal documents")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()
                Button {
                    viewModel.importContract()
                } label: {
                    Label(viewModel.fileName.isEmpty ? "Import Document" : "Replace", systemImage: "doc.badge.plus")
                }
                .buttonStyle(LanditPrimaryButtonStyle())
            }
            .padding(LanditSpacing.lg)

            Divider().background(Color.landitBorder)

            if viewModel.contractText.isEmpty {
                // Empty state
                VStack(spacing: LanditSpacing.xl) {
                    Spacer()
                    VStack(spacing: LanditSpacing.lg) {
                        Image(systemName: "doc.viewfinder")
                            .font(.system(size: 48))
                            .foregroundStyle(Color.landitPurple.opacity(0.6))
                        VStack(spacing: LanditSpacing.xs) {
                            Text("Scan a Contract or NDA")
                                .font(.landitSectionHeader)
                                .foregroundStyle(Color.landitTextPrimary)
                            Text("Import a PDF or text file to get an AI analysis of key terms, pitfalls, and suggested amendments")
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextSecondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 450)
                        }
                        Button {
                            viewModel.importContract()
                        } label: {
                            Label("Choose File", systemImage: "folder")
                        }
                        .buttonStyle(LanditPrimaryButtonStyle())
                    }
                    .padding(LanditSpacing.xxl)
                    .landitCard()
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding(LanditSpacing.xl)
            } else if viewModel.isAnalyzing {
                AIAnalyzingView(analysisType: "contract")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: LanditSpacing.lg) {
                        // File info + scan button
                        HStack {
                            if !viewModel.fileName.isEmpty {
                                HStack(spacing: LanditSpacing.xs) {
                                    Image(systemName: "doc.fill")
                                        .foregroundStyle(Color.landitPurple)
                                    Text(viewModel.fileName)
                                        .font(.landitBody)
                                        .foregroundStyle(Color.landitTextPrimary)
                                    Text("(\(viewModel.contractText.split(separator: " ").count) words)")
                                        .font(.landitCaption)
                                        .foregroundStyle(Color.landitTextTertiary)
                                }
                            }

                            Spacer()

                            Button {
                                Task { await viewModel.analyze() }
                            } label: {
                                HStack(spacing: LanditSpacing.xs) {
                                    Image(systemName: "sparkles")
                                    Text(viewModel.analysisResult == nil ? "Scan Contract" : "Re-scan")
                                }
                            }
                            .buttonStyle(LanditPrimaryButtonStyle())

                            AIModelPicker(feature: .contractAnalysis)
                        }

                        if let error = viewModel.error {
                            Text(error)
                                .font(.landitCaption)
                                .foregroundStyle(Color.landitRed)
                        }

                        if let result = viewModel.analysisResult {
                            // Document type + risk
                            HStack(spacing: LanditSpacing.lg) {
                                VStack(spacing: LanditSpacing.sm) {
                                    Text(result.documentType)
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(Color.landitTextPrimary)
                                    Text("Document Type")
                                        .font(.landitCaption)
                                        .foregroundStyle(Color.landitTextTertiary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(LanditSpacing.lg)
                                .landitCard()

                                VStack(spacing: LanditSpacing.sm) {
                                    Text(result.overallRisk.uppercased())
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(riskColor(result.overallRisk))
                                    Text("Overall Risk")
                                        .font(.landitCaption)
                                        .foregroundStyle(Color.landitTextTertiary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(LanditSpacing.lg)
                                .landitCard()
                            }

                            // Summary
                            VStack(alignment: .leading, spacing: LanditSpacing.sm) {
                                Text("Summary")
                                    .font(.landitSectionHeader)
                                    .foregroundStyle(Color.landitTextPrimary)
                                Text(result.summary)
                                    .font(.landitBody)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(LanditSpacing.lg)
                            .landitCard()

                            // Pitfalls
                            if !result.pitfalls.isEmpty {
                                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                                    Text("Pitfalls & Red Flags")
                                        .font(.landitSectionHeader)
                                        .foregroundStyle(Color.landitTextPrimary)
                                    ForEach(result.pitfalls) { pitfall in
                                        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                                            HStack {
                                                Image(systemName: "exclamationmark.triangle.fill")
                                                    .foregroundStyle(riskColor(pitfall.severity))
                                                Text(pitfall.risk)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(Color.landitTextPrimary)
                                                Spacer()
                                                Text(pitfall.severity.uppercased())
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundStyle(riskColor(pitfall.severity))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(riskColor(pitfall.severity).opacity(0.1))
                                                    .cornerRadius(4)
                                            }
                                            Text(pitfall.explanation)
                                                .font(.landitCaption)
                                                .foregroundStyle(Color.landitTextSecondary)
                                            if !pitfall.suggestedAmendment.isEmpty {
                                                HStack(alignment: .top, spacing: LanditSpacing.xs) {
                                                    Image(systemName: "arrow.right.circle.fill")
                                                        .foregroundStyle(Color.landitBlue)
                                                        .font(.system(size: 12))
                                                    Text("Suggested: \(pitfall.suggestedAmendment)")
                                                        .font(.landitCaption)
                                                        .foregroundStyle(Color.landitBlue)
                                                }
                                            }
                                        }
                                        .padding(LanditSpacing.md)
                                        .background(riskColor(pitfall.severity).opacity(0.05))
                                        .cornerRadius(LanditRadius.md)
                                    }
                                }
                                .padding(LanditSpacing.lg)
                                .landitCard()
                            }

                            // Key Terms
                            if !result.keyTerms.isEmpty {
                                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                                    Text("Key Terms")
                                        .font(.landitSectionHeader)
                                        .foregroundStyle(Color.landitTextPrimary)
                                    ForEach(result.keyTerms) { term in
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(term.term)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(Color.landitTextPrimary)
                                            Text(term.plainEnglish)
                                                .font(.landitCaption)
                                                .foregroundStyle(Color.landitTextSecondary)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(LanditSpacing.lg)
                                .landitCard()
                            }

                            // Obligations
                            if !result.obligations.isEmpty {
                                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                                    Text("Your Obligations")
                                        .font(.landitSectionHeader)
                                        .foregroundStyle(Color.landitTextPrimary)
                                    ForEach(result.obligations) { obligation in
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(obligation.description)
                                                    .font(.landitBody)
                                                    .foregroundStyle(Color.landitTextPrimary)
                                                Text("Deadline: \(obligation.deadline)")
                                                    .font(.landitCaption)
                                                    .foregroundStyle(Color.landitTextTertiary)
                                            }
                                            Spacer()
                                            Text(obligation.severity.uppercased())
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(riskColor(obligation.severity))
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(LanditSpacing.lg)
                                .landitCard()
                            }

                            // Suggested Amendments
                            if !result.suggestedAmendments.isEmpty {
                                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                                    Text("Suggested Amendments")
                                        .font(.landitSectionHeader)
                                        .foregroundStyle(Color.landitTextPrimary)
                                    ForEach(result.suggestedAmendments) { amendment in
                                        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                                            Text("Original:")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(Color.landitRed)
                                            Text(amendment.originalText)
                                                .font(.landitCaption)
                                                .foregroundStyle(Color.landitTextSecondary)
                                                .strikethrough()
                                            Text("Suggested:")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(Color.landitGreen)
                                                .padding(.top, 4)
                                            Text(amendment.suggestedText)
                                                .font(.landitCaption)
                                                .foregroundStyle(Color.landitTextPrimary)
                                            Text("Reason: \(amendment.reason)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(Color.landitTextTertiary)
                                                .italic()
                                                .padding(.top, 2)
                                        }
                                        .padding(LanditSpacing.md)
                                        .background(Color.landitGreen.opacity(0.05))
                                        .cornerRadius(LanditRadius.md)
                                    }
                                }
                                .padding(LanditSpacing.lg)
                                .landitCard()
                            }
                        }
                    }
                    .padding(LanditSpacing.xl)
                }
            }
        }
        .background(Color.landitBg)
        .task { await viewModel.loadCached() }
    }

    private func riskColor(_ risk: String) -> Color {
        switch risk.lowercased() {
        case "high": return Color.landitRed
        case "medium": return Color.landitYellow
        default: return Color.landitGreen
        }
    }
}
