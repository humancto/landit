import SwiftUI

/// Typeahead role picker — type to search 500+ roles across all domains, selected roles appear as chips.
struct RoleTypeaheadField: View {
    @Binding var selectedRoles: String  // newline-separated, syncs with viewModel.searchQueries
    @Binding var query: String
    @State private var suggestions: [JobRoles.Role] = []
    @State private var selectedIndex: Int = -1

    private var roleList: [String] {
        selectedRoles.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            HStack {
                Text("Roles")
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextSecondary)
                Spacer()
                if roleList.count > QueryExpander.maxUserQueries {
                    Text("Choose up to \(QueryExpander.maxUserQueries) roles")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitYellow)
                }
            }

            // Selected roles as chips
            if !roleList.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(roleList, id: \.self) { role in
                        roleChip(role)
                    }
                }

            }

            // Text input + suggestions
            VStack(spacing: 0) {
                HStack(spacing: LanditSpacing.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextTertiary)
                    TextField("Job title or keyword", text: $query)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .foregroundStyle(Color.landitTextPrimary)
                        .onSubmit {
                            if selectedIndex >= 0 && selectedIndex < suggestions.count {
                                addRole(suggestions[selectedIndex].title)
                            } else if let first = suggestions.first {
                                addRole(first.title)
                            } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                                addRole(query.trimmingCharacters(in: .whitespaces))
                            }
                        }
                }
                .padding(LanditSpacing.sm)

                // Suggestions dropdown
                if !suggestions.isEmpty && !query.isEmpty {
                    Divider().background(Color.landitBorder)
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, role in
                        suggestionRow(role, isSelected: index == selectedIndex)
                            .onTapGesture { addRole(role.title) }
                    }
                }
            }
            .background(Color.landitInput)
            .cornerRadius(LanditRadius.md)
            .onChange(of: query) { _, newValue in
                selectedIndex = -1
                suggestions = JobRoles.search(newValue)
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

            if roleList.isEmpty {
                Text("Press Return to add another role.")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
            }
        }
    }

    private func suggestionRow(_ role: JobRoles.Role, isSelected: Bool) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: iconForDomain(role.domain))
                .font(.system(size: 11))
                .foregroundStyle(colorForDomain(role.domain))
                .frame(width: 16)
            Text(role.title)
                .font(.system(size: 13))
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
            Text(role.domain.rawValue)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(colorForDomain(role.domain))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(colorForDomain(role.domain).opacity(0.1))
                .clipShape(Capsule())
        }
        .padding(.horizontal, LanditSpacing.sm)
        .padding(.vertical, 6)
        .background(isSelected ? Color.landitBlue.opacity(0.15) : Color.clear)
        .contentShape(Rectangle())
    }

    private func roleChip(_ role: String) -> some View {
        let domain = domainForRole(role)
        let color = domain.map { colorForDomain($0) } ?? Color.landitBlue
        let icon = domain.map { iconForDomain($0) } ?? "briefcase"

        return HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10))
            Text(role)
                .font(.system(size: 12, weight: .medium))
            Button {
                removeRole(role)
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

    private func addRole(_ title: String) {
        guard !roleList.contains(title) else {
            query = ""
            suggestions = []
            return
        }
        if selectedRoles.isEmpty {
            selectedRoles = title
        } else {
            selectedRoles += "\n" + title
        }
        query = ""
        suggestions = []
    }

    private func removeRole(_ role: String) {
        let remaining = roleList.filter { $0 != role }
        selectedRoles = remaining.joined(separator: "\n")
    }

    // MARK: - Helpers

    private func domainForRole(_ title: String) -> JobRoles.Domain? {
        JobRoles.allRoles.first { $0.title.lowercased() == title.lowercased() }?.domain
    }

    private func iconForDomain(_ domain: JobRoles.Domain) -> String {
        JobRoles.icon(for: domain)
    }

    private func colorForDomain(_ domain: JobRoles.Domain) -> Color {
        let rgb = JobRoles.colorRGB(for: domain)
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
}
