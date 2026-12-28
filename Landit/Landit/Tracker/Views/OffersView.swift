import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor @Observable
final class OffersViewModel {
    var offers: [Offer] = []
    var isLoading = false
    var aiAnalysis = ""
    var isAnalyzing = false
    var isImporting = false
    var importStatus = ""

    private var store: OfferStore?

    func setup(store: OfferStore) {
        self.store = store
    }

    func loadOffers() async {
        guard let store else { return }
        isLoading = true
        do {
            offers = try await store.fetchAll()
        } catch {
            ToastManager.shared.show("Couldn't load your offers", style: .error)
        }
        isLoading = false
    }

    func saveOffer(_ offer: Offer) async -> Bool {
        guard let store else { return false }
        guard offer.validCompensation else {
            ToastManager.shared.show("Check the amounts, bonus and vesting period before saving.", style: .error)
            return false
        }
        do {
            try await store.save(offer)
        } catch {
            ToastManager.shared.show("Couldn't save offer", style: .error)
            return false
        }
        aiAnalysis = ""
        await loadOffers()
        return true
    }

    func deleteOffer(_ id: String) async {
        guard let store else { return }
        do {
            try await store.delete(id: id)
        } catch {
            ToastManager.shared.show("Couldn't delete offer", style: .error)
            return
        }
        aiAnalysis = ""
        await loadOffers()
    }

    /// Opens a file picker, pulls text from the PDF / text file, and asks the AI
    /// to extract offer fields. Saves the result as a new Offer on success.
    func importOfferFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .plainText, .rtf]
        panel.allowsMultipleSelection = false
        panel.message = "Select an offer letter (PDF or text)"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let text = Self.extractText(from: url)
        guard !text.isEmpty else {
            ToastManager.shared.show("Couldn't read any text from that file", style: .error)
            return
        }

        Task { await extractAndSaveOffer(from: text, fileName: url.lastPathComponent) }
    }

    private static func extractText(from url: URL) -> String {
        if url.pathExtension.lowercased() == "pdf" {
            guard let doc = PDFDocument(url: url) else { return "" }
            var text = ""
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i), let s = page.string {
                    text += s + "\n"
                }
            }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let data = try? Data(contentsOf: url) {
            if let attr = try? NSAttributedString(data: data, options: [:], documentAttributes: nil) {
                return attr.string
            }
            if let s = String(data: data, encoding: .utf8) {
                return s
            }
        }
        return ""
    }

    private func extractAndSaveOffer(from text: String, fileName: String) async {
        isImporting = true
        importStatus = "Reading \(fileName)…"
        defer {
            isImporting = false
            importStatus = ""
        }

        guard let resolved = AIClientFactory.client(for: .offerAnalysis) else {
            if await saveLocalOfferFallback(from: text, fileName: fileName) {
                ToastManager.shared.show("Imported basic offer details locally — review the numbers", style: .warning)
            } else {
                ToastManager.shared.show("No AI provider configured and no compensation fields were recognized — add the offer manually", style: .error)
            }
            return
        }

        importStatus = "Asking AI to extract the numbers…"

        let prompt = """
        Extract job offer fields from the document below. Respond with ONLY a JSON object — no markdown, no prose. Use null for any field you cannot find. Numbers must be plain integers or decimals (no currency symbols, no commas).

        Schema:
        {
          "company": string | null,
          "baseSalary": integer | null,
          "equityValue": integer | null,
          "equityVestingYears": integer | null,
          "signingBonus": integer | null,
          "annualBonusPct": number | null,
          "remotePolicy": "remote" | "hybrid" | "onsite" | null,
          "ptoDays": integer | null,
          "benefitsNotes": string | null
        }

        Rules:
        - equityValue = total equity value across the full vesting period in USD.
        - If only annual grant is given, multiply by vesting years to get total.
        - annualBonusPct is a percent number (e.g. 15 for "15%"), not a fraction.
        - benefitsNotes should be a short summary (health, 401k, perks).

        Document:
        \(text)
        """

        do {
            let response = try await resolved.client.complete(prompt: prompt, model: resolved.modelID)
            let json = Self.stripJSONFence(response)
            guard let data = json.data(using: .utf8),
                  let extracted = try? JSONDecoder().decode(ExtractedOfferFields.self, from: data) else {
                if await saveLocalOfferFallback(from: text, fileName: fileName) {
                    ToastManager.shared.show("AI response was incomplete — imported basic details locally", style: .warning)
                } else {
                    ToastManager.shared.show("AI returned a response we couldn't parse — try a cleaner PDF or enter the offer manually", style: .error)
                }
                return
            }

            var offer = Offer.new(company: extracted.company)
            offer.baseSalary = extracted.baseSalary
            offer.equityValue = extracted.equityValue
            offer.equityVestingYears = extracted.equityVestingYears ?? 4
            offer.signingBonus = extracted.signingBonus
            offer.annualBonusPct = extracted.annualBonusPct
            offer.remotePolicy = extracted.remotePolicy
            offer.ptoDays = extracted.ptoDays
            offer.benefitsNotes = extracted.benefitsNotes ?? ""
            offer.notes = "Imported from \(fileName)"

            guard await saveOffer(offer) else { return }
            ToastManager.shared.show("Offer imported from \(fileName)", style: .success)
        } catch {
            if await saveLocalOfferFallback(from: text, fileName: fileName) {
                ToastManager.shared.show("AI extraction failed — imported basic details locally", style: .warning)
            } else {
                ToastManager.shared.show("AI extraction failed: \(error.localizedDescription)", style: .error)
            }
        }
    }

    private func saveLocalOfferFallback(from text: String, fileName: String) async -> Bool {
        guard var offer = OfferTextParser.parse(text, fileName: fileName) else { return false }
        offer.notes = "Imported from \(fileName). Basic compensation fields were extracted locally; review before relying on them."
        return await saveOffer(offer)
    }

    /// AI responses sometimes wrap JSON in ```json fences; strip them.
    private static func stripJSONFence(_ s: String) -> String {
        var out = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.hasPrefix("```") {
            if let firstNewline = out.firstIndex(of: "\n") {
                out = String(out[out.index(after: firstNewline)...])
            }
            if out.hasSuffix("```") {
                out = String(out.dropLast(3))
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Real (non-sample) offers available to compare.
    var realOfferCount: Int { offers.filter { !SampleData.isSampleOfferID($0.id) }.count }

    func analyzeOffers() async {
        guard let store else { return }
        let compareOffers: [Offer]
        do {
            compareOffers = try await OfferComparisonPrompt.compareSet(store: store)
        } catch {
            ToastManager.shared.show("Couldn't load your offers", style: .error)
            return
        }
        guard OfferComparisonPrompt.canCompare(compareOffers) else {
            ToastManager.shared.show(OfferComparisonPrompt.notEnoughRealOffersCaption, style: .error)
            return
        }
        isAnalyzing = true
        aiAnalysis = ""

        guard let resolved = AIClientFactory.client(for: .offerAnalysis) else {
            ToastManager.shared.show("No AI provider configured", style: .error)
            isAnalyzing = false
            return
        }
        let client = resolved.client
        let model = resolved.modelID

        let prompt = OfferComparisonPrompt.build(offers: compareOffers)

        do {
            let response = try await client.complete(prompt: prompt, model: model)
            aiAnalysis = response
        } catch {
            ToastManager.shared.show("AI analysis failed: \(error.localizedDescription)", style: .error)
        }
        isAnalyzing = false
    }
}

/// AI-extracted offer fields. All optional — the AI fills in what it can find.
struct ExtractedOfferFields: Decodable {
    let company: String?
    let baseSalary: Int?
    let equityValue: Int?
    let equityVestingYears: Int?
    let signingBonus: Int?
    let annualBonusPct: Double?
    let remotePolicy: String?
    let ptoDays: Int?
    let benefitsNotes: String?
}

/// Conservative, deterministic extraction used when no AI provider is
/// configured or an AI response cannot be parsed. It intentionally extracts
/// only strongly-labelled numeric fields so a malformed document never turns
/// an arbitrary number into compensation data.
struct OfferTextParser {
    static func parse(_ text: String, fileName: String = "offer letter") -> Offer? {
        var offer = Offer.new()
        offer.baseSalary = firstAmount(after: ["base salary", "base compensation", "annual salary"], in: text)
        offer.equityValue = firstAmount(after: ["equity value", "equity grant", "stock grant", "rsu"], in: text)
        offer.signingBonus = firstAmount(after: ["signing bonus", "sign-on bonus", "sign on bonus"], in: text)
        offer.annualBonusPct = firstPercent(in: text)
        offer.ptoDays = firstDays(in: text)
        offer.equityVestingYears = firstYears(in: text) ?? 4

        let lowercased = text.lowercased()
        if lowercased.contains("fully remote") || lowercased.contains("100% remote") || lowercased.contains("work remotely") {
            offer.remotePolicy = "remote"
        } else if lowercased.contains("hybrid") {
            offer.remotePolicy = "hybrid"
        } else if lowercased.contains("on-site") || lowercased.contains("onsite") || lowercased.contains("in office") {
            offer.remotePolicy = "onsite"
        }

        guard offer.baseSalary != nil || offer.equityValue != nil || offer.signingBonus != nil ||
              offer.annualBonusPct != nil || offer.ptoDays != nil || offer.remotePolicy != nil else {
            return nil
        }
        offer.notes = "Imported from \(fileName)"
        return offer
    }

    private static func firstAmount(after labels: [String], in text: String) -> Int? {
        let alternatives = labels.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let pattern = "(?i)(?:\(alternatives))[^\\d$]{0,80}\\$?\\s*([\\d]{1,3}(?:,[\\d]{3})+|[\\d]{4,6})"
        return firstInteger(capture: 1, pattern: pattern, in: text)
    }

    private static func firstPercent(in text: String) -> Double? {
        let pattern = "(?i)(?:(?:annual|target|performance|discretionary)[^%\\d]{0,50}(\\d{1,2}(?:\\.\\d+)?)\\s*%|(\\d{1,2}(?:\\.\\d+)?)\\s*%[^.\\n]{0,50}(?:annual|target|performance|bonus))"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        for capture in 1...2 {
            let range = match.range(at: capture)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { continue }
            return Double(text[swiftRange])
        }
        return nil
    }

    private static func firstDays(in text: String) -> Int? {
        let pattern = "(?i)(?:pto|paid time off|vacation)[^\\d]{0,40}(\\d{1,3})\\s*days?"
        return firstInteger(capture: 1, pattern: pattern, in: text)
    }

    private static func firstYears(in text: String) -> Int? {
        let pattern = "(?i)(?:equity|rsu|vesting)[^\\d]{0,60}(\\d{1,2})\\s*years?"
        return firstInteger(capture: 1, pattern: pattern, in: text)
    }

    private static func firstInteger(capture: Int, pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        let range = match.range(at: capture)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
        return Int(text[swiftRange].replacingOccurrences(of: ",", with: ""))
    }
}

struct OffersView: View {
    @State private var viewModel = OffersViewModel()
    @State private var showAddSheet = false
    @State private var removing: Offer?
    let store: OfferStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LanditSpacing.xl) {
                HStack(alignment: .top, spacing: LanditSpacing.md) {
                    AISectionHeader(
                        title: "Offers",
                        tagline: "Compare compensation and benefits",
                        icon: "scalemass.fill",
                        tint: .landitGreen
                    )

                    Spacer(minLength: LanditSpacing.md)

                    HStack(spacing: LanditSpacing.sm) {
                        Button("Add offer") { showAddSheet = true }
                            .buttonStyle(LanditSecondaryButtonStyle(color: .routeAccent))
                            .font(.landitCaption)
                            .foregroundStyle(Color.landitTextSecondary)

                        if viewModel.offers.count >= 2 {
                            AIModelPicker(feature: .offerAnalysis)
                            Button {
                                Task { await viewModel.analyzeOffers() }
                            } label: {
                                HStack(spacing: 4) {
                                    if viewModel.isAnalyzing {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 11))
                                    }
                                    Text("Compare with AI")
                                        .font(.system(size: 13, weight: .medium))
                                }
                            }
                            .buttonStyle(LanditSecondaryButtonStyle())
                            .disabled(viewModel.isAnalyzing || viewModel.realOfferCount < OfferComparisonPrompt.minimumOffers)
                            .help(viewModel.realOfferCount < OfferComparisonPrompt.minimumOffers
                                  ? OfferComparisonPrompt.notEnoughRealOffersCaption : "Ask AI to compare your offers")

                            if viewModel.realOfferCount < OfferComparisonPrompt.minimumOffers {
                                Text(OfferComparisonPrompt.notEnoughRealOffersCaption)
                                    .font(.landitCaption)
                                    .foregroundStyle(Color.landitTextSecondary)
                            }

                            OfferShareControls(offers: viewModel.offers)
                        }

                        Button {
                            viewModel.importOfferFromFile()
                        } label: {
                            HStack(spacing: 6) {
                                if viewModel.isImporting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "doc.badge.plus")
                                        .font(.system(size: 12))
                                }
                                Text(viewModel.isImporting ? "Importing…" : "Import Offer")
                                    .font(.system(size: 13, weight: .medium))
                            }
                        }
                        .buttonStyle(LanditPrimaryButtonStyle())
                        .disabled(viewModel.isImporting)
                    }
                }

                if viewModel.isImporting && !viewModel.importStatus.isEmpty {
                    HStack(spacing: LanditSpacing.sm) {
                        ProgressView().controlSize(.small)
                        Text(viewModel.importStatus)
                            .font(.landitSmall)
                            .foregroundStyle(Color.landitTextSecondary)
                        Spacer()
                    }
                    .padding(LanditSpacing.md)
                    .background(Color.landitPurple.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: LanditRadius.md)
                            .stroke(Color.landitPurple.opacity(0.2), lineWidth: 1)
                    )
                    .cornerRadius(LanditRadius.md)
                }

                if viewModel.isLoading {
                    HStack(spacing: LanditSpacing.md) {
                        ForEach(0..<3, id: \.self) { _ in SkeletonCardView() }
                    }
                    .padding(LanditSpacing.lg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if viewModel.offers.isEmpty {
                    VStack(spacing: LanditSpacing.lg) {
                        IllustratedEmptyState(
                            mascot: DragonMascot(size: 120),
                            title: "No Offers Yet",
                            message: "Enter the numbers yourself, or import a PDF. AI extraction sends letter text to your configured provider."
                        )
                        Button {
                            viewModel.importOfferFromFile()
                        } label: {
                            Label(viewModel.isImporting ? "Importing…" : "Import Offer PDF", systemImage: "doc.badge.plus")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .buttonStyle(LanditPrimaryButtonStyle())
                        .disabled(viewModel.isImporting)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    if viewModel.offers.count == 1 {
                        HStack(spacing: LanditSpacing.sm) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.landitPurple)
                            Text(viewModel.realOfferCount == 0
                                 ? "This example is excluded from comparisons. Add two offers to compare your options."
                                 : "Add a second offer to compare compensation and benefits.")
                                .font(.landitSmall)
                                .foregroundStyle(Color.landitTextSecondary)
                            Spacer()
                        }
                        .padding(LanditSpacing.md)
                        .background(Color.landitPurple.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: LanditRadius.md)
                                .stroke(Color.landitPurple.opacity(0.25), lineWidth: 1)
                        )
                        .cornerRadius(LanditRadius.md)
                    }

                    comparisonTable

                    if !viewModel.aiAnalysis.isEmpty {
                        VStack(alignment: .leading, spacing: LanditSpacing.md) {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.landitPurple)
                                Text("AI Comparison")
                                    .font(.landitSectionHeader)
                                    .foregroundStyle(Color.landitTextPrimary)
                                Spacer()
                                Button {
                                    viewModel.aiAnalysis = ""
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Color.landitTextSecondary)
                                }
                                .buttonStyle(.plain)
                                .contentShape(Rectangle())
                            }
                            Text(viewModel.aiAnalysis)
                                .font(.landitBody)
                                .foregroundStyle(Color.landitTextPrimary)
                                .textSelection(.enabled)
                        }
                        .landitCard()
                    }

                    if viewModel.isAnalyzing {
                        HStack(spacing: LanditSpacing.sm) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Analyzing your offers...")
                                .font(.landitSmall)
                                .foregroundStyle(Color.landitTextSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .landitCard()
                    }
                }
            }
            .padding(LanditSpacing.xl)
        }
        .background(Color.landitBg)
        .task {
            viewModel.setup(store: store)
            await viewModel.loadOffers()
        }
        .sheet(isPresented: $showAddSheet) {
            AddOfferSheet { offer in await viewModel.saveOffer(offer) }
        }
        .alert("Delete this offer?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { offer in
            Button("Delete", role: .destructive) { Task { await viewModel.deleteOffer(offer.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { offer in
            Text("The offer from \(offer.company ?? "this employer") will be removed from this Mac.")
        }
    }

    private var comparisonTable: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: LanditSpacing.lg) {
                // Labels column
                VStack(alignment: .trailing, spacing: 0) {
                    headerLabel("")
                    rowLabel("Base Salary")
                    rowLabel("Equity (Total)")
                    rowLabel("Vesting Years")
                    rowLabel("Signing Bonus")
                    rowLabel("Annual Bonus %")
                    rowLabel("Total Year 1")
                    rowLabel("Remote Policy")
                    rowLabel("PTO Days")
                    rowLabel("Status")
                }
                .frame(width: 120)

                ForEach(viewModel.offers) { offer in
                    offerColumn(offer)
                }
            }
        }
        .landitCard()
    }

    private func offerColumn(_ offer: Offer) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(SampleData.isSampleOfferID(offer.id) ? "Example" : (offer.company ?? "Offer"))
                    .lineLimit(1).help(offer.company ?? "Offer")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.landitTextPrimary)
                Button {
                    removing = offer
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.landitRed)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete offer")
                .contentShape(Rectangle())
            }
            .frame(height: 36)
            rowValue(offer.baseSalary.map { formatCurrency($0) } ?? "—")
            rowValue(offer.equityValue.map { formatCurrency($0) } ?? "—")
            rowValue("\(offer.equityVestingYears) years")
            rowValue(offer.signingBonus.map { formatCurrency($0) } ?? "—")
            rowValue(offer.annualBonusPct.map { "\($0.formatted())%" } ?? "—")
            rowValue(formatCurrency(offer.totalFirstYearComp), highlight: true)
            rowValue(offer.remotePolicy ?? "—")
            rowValue(offer.ptoDays.map { "\($0)" } ?? "—")
            rowValue(offer.status.capitalized)
        }
        .frame(width: 160)
    }

    private func headerLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.landitTextPrimary)
            .frame(height: 36)
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text)
            .font(.landitSmall)
            .foregroundStyle(Color.landitTextSecondary)
            .frame(height: 32)
    }

    private func rowValue(_ text: String, highlight: Bool = false) -> some View {
        Text(text)
            .font(highlight ? .system(size: 13, weight: .bold, design: .monospaced) : .system(size: 12, design: .monospaced))
            .foregroundStyle(highlight ? Color.landitGreen : Color.landitTextPrimary)
            .frame(height: 32)
    }

    private func formatCurrency(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "$\(value)"
    }
}

// MARK: - Add Offer Sheet

struct AddOfferSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var company = ""
    @State private var baseSalary = ""
    @State private var equityValue = ""
    @State private var vestingYears = "4"
    @State private var signingBonus = ""
    @State private var annualBonusPct = ""
    @State private var remotePolicy = ""
    @State private var ptoDays = ""
    @State private var benefitsNotes = ""
    @State private var notes = ""
    @State private var status = "pending"
    @State private var problem: String?
    @State private var saving = false
    var onSave: (Offer) async -> Bool

    var body: some View {
        VStack(spacing: LanditSpacing.lg) {
            Text("Add Offer")
                .font(.landitSectionHeader)
                .foregroundStyle(Color.landitTextPrimary)

            ScrollView {
                VStack(spacing: LanditSpacing.md) {
                offerField("Company", text: $company)
                offerField("Base Salary ($)", text: $baseSalary)
                offerField("Equity Total ($)", text: $equityValue)
                offerField("Vesting Years", text: $vestingYears)
                offerField("Signing Bonus ($)", text: $signingBonus)
                offerField("Annual Bonus %", text: $annualBonusPct)
                offerField("Remote Policy", text: $remotePolicy)
                offerField("PTO Days", text: $ptoDays)

                VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                    Text("Benefits Notes")
                        .font(.landitSmall)
                        .foregroundStyle(Color.landitTextSecondary)
                    TextEditor(text: $benefitsNotes)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextPrimary)
                        .frame(height: 60)
                        .padding(4)
                        .background(Color.landitInput)
                        .cornerRadius(LanditRadius.sm)
                }

                Picker("Status", selection: $status) {
                    ForEach(OfferStatus.allCases, id: \.rawValue) { s in
                        Text(s.rawValue.capitalized).tag(s.rawValue)
                    }
                }
                .pickerStyle(.menu)
                }
                .padding(.horizontal, 3)
            }
            if let problem { Text(problem).foregroundStyle(Color.landitRed).font(.callout) }
            HStack {
                Button("Cancel") { dismiss() }.disabled(saving)
                Spacer()
                Button("Save") {
                    let employer = company.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !employer.isEmpty else { problem = "Enter the company name."; return }
                    guard [baseSalary, equityValue, signingBonus].allSatisfy({ $0.isEmpty || Offer.wholeDollars($0) != nil }),
                          Int(vestingYears) != nil, ptoDays.isEmpty || Int(ptoDays) != nil,
                          annualBonusPct.isEmpty || Double(annualBonusPct) != nil else {
                        problem = "Use whole dollars and days. Enter a number for the bonus percentage."
                        return
                    }
                    var offer = Offer.new(company: employer)
                    offer.baseSalary = Offer.wholeDollars(baseSalary)
                    offer.equityValue = Offer.wholeDollars(equityValue)
                    offer.equityVestingYears = Int(vestingYears) ?? 4
                    offer.signingBonus = Offer.wholeDollars(signingBonus)
                    offer.annualBonusPct = Double(annualBonusPct)
                    offer.remotePolicy = remotePolicy.isEmpty ? nil : remotePolicy
                    offer.ptoDays = Int(ptoDays)
                    offer.benefitsNotes = benefitsNotes
                    offer.notes = notes
                    offer.status = status
                    guard offer.validCompensation else {
                        problem = "Check for negative amounts, invalid percentages or a zero vesting period."
                        return
                    }
                    saving = true
                    Task {
                        if await onSave(offer) { dismiss() }
                        else { problem = "Couldn’t save. Your edits are still here." }
                        saving = false
                    }
                }
                .buttonStyle(LanditPrimaryButtonStyle()).disabled(saving)
            }
        }
        .padding(LanditSpacing.xl)
        .frame(width: 440, height: 560)
        .interactiveDismissDisabled(saving)
        .background(Color.landitCard)
    }

    private func offerField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text(label)
                .font(.landitSmall)
                .foregroundStyle(Color.landitTextSecondary)
            TextField("", text: text).accessibilityLabel(label)
                .textFieldStyle(.roundedBorder)
                .font(.landitBody)
                .foregroundStyle(Color.landitTextPrimary)
                .padding(LanditSpacing.sm)
                .background(Color.landitInput)
                .cornerRadius(LanditRadius.sm)
        }
    }
}
