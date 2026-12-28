import SwiftUI

/// Typeahead location picker — shows suggestions as user types, selected locations appear as chips.
struct LocationTypeaheadField: View {
    @Binding var selectedLocations: String  // newline-separated, syncs with viewModel.locations
    var draft: Binding<String>? = nil
    @State private var localQuery = ""
    private var query: String {
        get { draft?.wrappedValue ?? localQuery }
        nonmutating set {
            if let draft { draft.wrappedValue = newValue } else { localQuery = newValue }
        }
    }
    @State private var suggestions: [LocationEntry] = []
    @State private var selectedIndex: Int = -1

    private var locationList: [String] {
        selectedLocations.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            Text("Locations")
                .font(.landitSmall)
                .foregroundStyle(Color.landitTextSecondary)

            // Selected locations as chips
            if !locationList.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(locationList, id: \.self) { loc in
                        locationChip(loc)
                    }
                }
            }

            // Text input + suggestions in one rounded container
            VStack(spacing: 0) {
                HStack(spacing: LanditSpacing.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextTertiary)
                    TextField("City, state or Remote", text: draft ?? $localQuery)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .foregroundStyle(Color.landitTextPrimary)
                        .onSubmit {
                            if selectedIndex >= 0 && selectedIndex < suggestions.count {
                                addLocation(suggestions[selectedIndex])
                            } else if let first = suggestions.first {
                                addLocation(first)
                            } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                                addCustomLocation(query.trimmingCharacters(in: .whitespaces))
                            }
                        }
                }
                .padding(LanditSpacing.sm)

                // Suggestions dropdown
                if !suggestions.isEmpty && !query.isEmpty {
                    Divider().background(Color.landitBorder)
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, entry in
                        suggestionRow(entry, isSelected: index == selectedIndex)
                            .onTapGesture { addLocation(entry) }
                    }
                }
            }
            .background(Color.landitInput)
            .cornerRadius(LanditRadius.md)
            .onChange(of: query) { _, newValue in
                selectedIndex = -1
                suggestions = USLocations.search(newValue)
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

            if locationList.isEmpty {
                Text("Add locations for your job search. Use state names for state-wide search.")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextTertiary)
            }
        }
    }

    private func suggestionRow(_ entry: LocationEntry, isSelected: Bool) -> some View {
        HStack(spacing: LanditSpacing.sm) {
            Image(systemName: iconForType(entry.type))
                .font(.system(size: 11))
                .foregroundStyle(colorForType(entry.type))
                .frame(width: 16)
            Text(entry.display)
                .font(.system(size: 13))
                .foregroundStyle(Color.landitTextPrimary)
            Spacer()
            Text(labelForType(entry.type))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(colorForType(entry.type))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(colorForType(entry.type).opacity(0.1))
                .clipShape(Capsule())
        }
        .padding(.horizontal, LanditSpacing.sm)
        .padding(.vertical, 6)
        .background(isSelected ? Color.landitBlue.opacity(0.15) : Color.clear)
        .contentShape(Rectangle())
    }

    private func locationChip(_ location: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: chipIcon(location))
                .font(.system(size: 10))
            Text(location)
                .font(.system(size: 12, weight: .medium))
            Button {
                removeLocation(location)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(chipColor(location))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(chipColor(location).opacity(0.1))
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.sm)
                .stroke(chipColor(location).opacity(0.3), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: LanditRadius.sm))
    }

    // MARK: - Actions

    private func addLocation(_ entry: LocationEntry) {
        appendLocation(entry.searchValue)
    }

    private func addCustomLocation(_ text: String) {
        appendLocation(text)
    }

    private func appendLocation(_ value: String) {
        defer { query = ""; suggestions = [] }
        guard !locationList.contains(value) else { return }
        selectedLocations = selectedLocations.isEmpty ? value : selectedLocations + "\n" + value
    }

    private func removeLocation(_ location: String) {
        let remaining = locationList.filter { $0 != location }
        selectedLocations = remaining.joined(separator: "\n")
    }

    // MARK: - Helpers

    private func iconForType(_ type: LocationEntry.LocationType) -> String {
        switch type {
        case .city: return "building.2"
        case .state: return "map"
        case .remote: return "wifi"
        }
    }

    private func colorForType(_ type: LocationEntry.LocationType) -> Color {
        switch type {
        case .city: return .landitBlue
        case .state: return .landitPurple
        case .remote: return .landitGreen
        }
    }

    private func labelForType(_ type: LocationEntry.LocationType) -> String {
        switch type {
        case .city: return "City"
        case .state: return "State-wide"
        case .remote: return "Remote"
        }
    }

    private func chipIcon(_ location: String) -> String {
        if location.lowercased() == "remote" { return "wifi" }
        if USLocations.states.contains(where: { $0.name == location }) { return "map" }
        return "mappin"
    }

    private func chipColor(_ location: String) -> Color {
        if location.lowercased() == "remote" { return .landitGreen }
        if USLocations.states.contains(where: { $0.name == location }) { return .landitPurple }
        return .landitBlue
    }
}

// MARK: - FlowLayout for chips

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = layout(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y), proposal: .unspecified)
        }
    }

    private func layout(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return (CGSize(width: maxWidth, height: y + rowHeight), positions)
    }
}
