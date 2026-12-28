import SwiftUI

/// Typeahead company picker — search 15K+ companies across Greenhouse, Lever, and Ashby.
/// Selected companies appear as platform-colored chips. Also supports pasting ATS URLs.
struct CompanyTypeaheadField: View {
    @Binding var selectedCompanies: [CompanySlug]
    @State private var query: String = ""
    @State private var suggestions: [CompanySlug] = []
    @State private var selectedIndex: Int = -1
    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            HStack {
                Text("Company Job Boards")
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextSecondary)
                Spacer()
                Text("\(selectedCompanies.count) selected")
                    .font(.landitCaption)
                    .foregroundStyle(selectedCompanies.isEmpty ? Color.landitTextTertiary : Color.landitGreen)
                if !selectedCompanies.isEmpty {
                    let gh = selectedCompanies.filter { $0.platform == .greenhouse }.count
                    let lv = selectedCompanies.filter { $0.platform == .lever }.count
                    let ab = selectedCompanies.filter { $0.platform == .ashby }.count
                    Text("(\(gh) GH / \(lv) LV / \(ab) AB)")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
            }

            // Selected companies as chips
            if !selectedCompanies.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(selectedCompanies) { company in
                        companyChip(company)
                    }
                }
            }

            // Text input + suggestions
            VStack(spacing: 0) {
                HStack(spacing: LanditSpacing.sm) {
                    Image(systemName: "building.2")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextTertiary)
                    TextField("Search companies or paste a career page URL...", text: $query)
                        .textFieldStyle(.plain)
                        .font(.landitMono)
                        .foregroundStyle(Color.landitTextPrimary)
                        .onSubmit {
                            handleSubmit()
                        }
                }
                .padding(LanditSpacing.sm)

                // Suggestions dropdown
                if !suggestions.isEmpty && !query.isEmpty {
                    Divider().background(Color.landitBorder)
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, company in
                                suggestionRow(company, isSelected: index == selectedIndex)
                                    .onTapGesture { addCompany(company) }

                            }
                        }
                    }
                    .frame(maxHeight: 200)
                }
            }
            .background(Color.landitInput)
            .cornerRadius(LanditRadius.md)
            .onChange(of: query) { _, newValue in
                selectedIndex = -1
                updateSuggestions(newValue)
            }
            .onKeyPress(.upArrow) {
                if selectedIndex > 0 { selectedIndex -= 1 }
                return .handled
            }
            .onKeyPress(.downArrow) {
                if selectedIndex < suggestions.count - 1 { selectedIndex += 1 }
                return .handled
            }
            .onKeyPress(.escape) {
                query = ""
                suggestions = []
                return .handled
            }

            if selectedCompanies.isEmpty {
                Text("Search 15,000+ companies across Greenhouse, Lever, and Ashby. Or paste a career page URL to auto-detect.")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
    }

    // MARK: - Suggestion Row

    private func suggestionRow(_ company: CompanySlug, isSelected: Bool) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: iconForPlatform(company.platform))
                .font(.system(size: 11))
                .foregroundStyle(colorForPlatform(company.platform))
                .frame(width: 16)
            Text(company.name)
                .font(.system(size: 13))
                .foregroundStyle(Color.landitTextPrimary)
            if company.name.lowercased() != company.slug.lowercased() {
                Text(company.slug)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
            }
            Spacer()
            Text(company.platform.displayName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(colorForPlatform(company.platform))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(colorForPlatform(company.platform).opacity(0.1))
                .clipShape(Capsule())
            if selectedCompanies.contains(company) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitGreen)
            }
        }
        .padding(.horizontal, LanditSpacing.sm)
        .padding(.vertical, 6)
        .background(isSelected ? Color.landitBlue.opacity(0.15) : Color.clear)
        .contentShape(Rectangle())
    }

    // MARK: - Chip

    private func companyChip(_ company: CompanySlug) -> some View {
        let color = colorForPlatform(company.platform)
        return HStack(spacing: 4) {
            Image(systemName: iconForPlatform(company.platform))
                .font(.system(size: 10))
            Text(company.name)
                .font(.system(size: 12, weight: .medium))
            Text(company.platform.displayName)
                .font(.system(size: 9))
                .foregroundStyle(color.opacity(0.7))
            Button {
                removeCompany(company)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.1))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(color.opacity(0.3), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))

    }

    // MARK: - Actions

    private func handleSubmit() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Try URL detection first
        if trimmed.contains("greenhouse.io") || trimmed.contains("lever.co") || trimmed.contains("ashbyhq.com") {
            if let detected = CompanyDatabase.detectFromURL(trimmed) {
                addCompany(detected)
                return
            }
        }

        // Use selected suggestion or first suggestion
        if selectedIndex >= 0 && selectedIndex < suggestions.count {
            addCompany(suggestions[selectedIndex])
        } else if let first = suggestions.first {
            addCompany(first)
        }
    }

    private func updateSuggestions(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // URL detection — show detected company as sole suggestion
        if trimmed.contains("greenhouse.io") || trimmed.contains("lever.co") || trimmed.contains("ashbyhq.com") {
            if let detected = CompanyDatabase.detectFromURL(trimmed) {
                suggestions = [detected]
                return
            }
        }

        suggestions = CompanyDatabase.search(trimmed, limit: 20)
    }

    private func addCompany(_ company: CompanySlug) {
        guard !selectedCompanies.contains(company) else {
            query = ""
            suggestions = []
            return
        }
        selectedCompanies.append(company)
        query = ""
        suggestions = []
    }

    private func removeCompany(_ company: CompanySlug) {
        selectedCompanies.removeAll { $0.id == company.id }
    }

    // MARK: - Helpers

    private func iconForPlatform(_ platform: ATSPlatform) -> String {
        switch platform {
        case .greenhouse: return "leaf"
        case .lever: return "gearshape"
        case .ashby: return "star"
        }
    }

    private func colorForPlatform(_ platform: ATSPlatform) -> Color {
        switch platform {
        case .greenhouse: return .landitGreen
        case .lever: return .landitBlue
        case .ashby: return .landitPurple
        }
    }
}
