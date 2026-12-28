import SwiftUI

/// Simplified role typeahead for onboarding — reuses JobRoles data but with cleaner labels.
struct OnboardingRoleTypeaheadField: View {
    @Binding var selectedRoles: String  // newline-separated
    @State private var query: String = ""
    @State private var suggestions: [JobRoles.Role] = []
    @State private var selectedIndex: Int = -1

    private var roleList: [String] {
        selectedRoles.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text("Target Roles")
                .font(.landitLabel)
                .foregroundStyle(Color.landitTextSecondary)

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
                    TextField("Search roles (e.g. Software Engineer, Nurse, Analyst)...", text: $query)
                        .textFieldStyle(.plain)
                        .font(.landitBody)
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

                if !suggestions.isEmpty && !query.isEmpty {
                    Divider().background(Color.landitBorder)
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(suggestions.prefix(8).enumerated()), id: \.element.id) { index, role in
                                suggestionRow(role, isSelected: index == selectedIndex)
                                    .onTapGesture { addRole(role.title) }
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                }
            }
            .background(Color.landitInput)
            .cornerRadius(LanditRadius.md)
            .overlay(
                RoundedRectangle(cornerRadius: LanditRadius.md)
                    .stroke(Color.landitBorder.opacity(0.3), lineWidth: 0.5)
            )
            .onChange(of: query) { _, newValue in
                selectedIndex = -1
                suggestions = JobRoles.search(newValue)
            }
            .onKeyPress(.upArrow) {
                if selectedIndex > 0 { selectedIndex -= 1 }
                return .handled
            }
            .onKeyPress(.downArrow) {
                if selectedIndex < min(suggestions.count, 8) - 1 { selectedIndex += 1 }
                return .handled
            }
            .onKeyPress(.escape) {
                query = ""
                suggestions = []
                return .handled
            }

            if roleList.isEmpty {
                Text("500+ roles across Tech, Healthcare, Finance, Marketing, and more. Or type any custom role.")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
    }

    private func suggestionRow(_ role: JobRoles.Role, isSelected: Bool) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: JobRoles.icon(for: role.domain))
                .font(.system(size: 11))
                .foregroundStyle(domainColor(role.domain))
                .frame(width: 16)
            Text(role.title)
                .font(.system(size: 13))
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
            Text(role.domain.rawValue)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(domainColor(role.domain))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(domainColor(role.domain).opacity(0.1))
                .clipShape(Capsule())
        }
        .padding(.horizontal, LanditSpacing.sm)
        .padding(.vertical, 6)
        .background(isSelected ? Color.landitBlue.opacity(0.15) : Color.clear)
        .contentShape(Rectangle())
    }

    private func roleChip(_ role: String) -> some View {
        let domain = JobRoles.allRoles.first { $0.title.lowercased() == role.lowercased() }?.domain
        let color = domain.map { domainColor($0) } ?? Color.landitBlue

        return HStack(spacing: 4) {
            Image(systemName: domain.map { JobRoles.icon(for: $0) } ?? "briefcase")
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
            .contentShape(Rectangle())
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

    private func addRole(_ title: String) {
        guard !roleList.contains(title) else { query = ""; suggestions = []; return }
        selectedRoles = selectedRoles.isEmpty ? title : selectedRoles + "\n" + title
        query = ""
        suggestions = []
    }

    private func removeRole(_ role: String) {
        selectedRoles = roleList.filter { $0 != role }.joined(separator: "\n")
    }

    private func domainColor(_ domain: JobRoles.Domain) -> Color {
        let rgb = JobRoles.colorRGB(for: domain)
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
}
