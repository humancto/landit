import SwiftUI
import GRDB

@MainActor @Observable
final class ContactsListViewModel {
    var contacts: [Contact] = []
    var selectedContact: Contact?
    var searchText: String = ""
    var showAddSheet = false
    var isLoading = true
    var loadError: String?
    var connectionFilter: ConnectionStatus? = nil

    private var store: ContactStore?
    private var observationTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?

    func setup(store: ContactStore) {
        self.store = store
    }

    var filtered: [Contact] {
        guard let filter = connectionFilter else { return contacts }
        return contacts.filter { $0.connectionStatus == filter.rawValue }
    }

    func debouncedSearch() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            restartObservation()
        }
    }

    func startObserving() {
        restartObservation()
    }

    func stopObserving() {
        observationTask?.cancel()
        observationTask = nil
    }

    func restartObservation() {
        observationTask?.cancel()
        let currentSearch = searchText.isEmpty ? nil : searchText

        let observation = ValueObservation.tracking { db -> [Contact] in
            if let search = currentSearch, !search.isEmpty {
                return try Contact
                    .filter(
                        Column("name").like("%\(search)%") ||
                        Column("company").like("%\(search)%")
                    )
                    .order(Column("name").asc)
                    .fetchAll(db)
            }
            return try Contact.order(Column("name").asc).fetchAll(db)
        }

        observationTask = Task {
            do {
                for try await results in observation.values(in: AppDatabase.shared.dbWriter) {
                    self.contacts = results
                    self.isLoading = false
                    self.loadError = nil
                }
            } catch {
                if !(error is CancellationError) {
                    self.loadError = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    func deleteContact(_ id: String) async {
        guard let store else { return }
        do {
            try await store.delete(id: id)
        } catch {
            ToastManager.shared.show("Couldn't delete contact", style: .error)
        }
        // No need to manually reload — observation will push updated data
    }

    func saveContact(_ contact: Contact) async {
        guard let store else { return }
        do {
            try await store.save(contact)
        } catch {
            ToastManager.shared.show("Couldn't save contact", style: .error)
            return
        }
    }
}

struct ContactsListView: View {
    @State private var viewModel = ContactsListViewModel()
    @State private var copiedContactId: String?
    @State private var appeared = false
    let store: ContactStore

    // Grid: responsive cards, min 260 wide
    private let columns = [GridItem(.adaptive(minimum: 260, maximum: 360), spacing: LanditSpacing.md)]

    var body: some View {
        VStack(spacing: 0) {
            header

            SearchBar(text: $viewModel.searchText, placeholder: "Search by name or company…")
                .padding(.horizontal, LanditSpacing.xl)
                .padding(.bottom, LanditSpacing.sm)

            // Connection status filter chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(nil, label: "All", tint: .landitBlue)
                    filterChip(.connected, label: "Connected", tint: .landitGreen)
                    filterChip(.pending, label: "Pending", tint: .landitYellow)
                    filterChip(.referred, label: "Referred", tint: .landitPurple)
                    filterChip(ConnectionStatus.none, label: "No Contact", tint: .landitTextTertiary)
                }
                .padding(.horizontal, LanditSpacing.xl)
            }
            .padding(.bottom, LanditSpacing.md)

            Divider().background(Color.landitBorder)

            if viewModel.isLoading {
                VStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { _ in SkeletonRowView() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let loadError = viewModel.loadError {
                GracefulErrorView(
                    message: "We couldn't load your contacts right now",
                    details: loadError,
                    retryAction: { viewModel.startObserving() }
                )
            } else if viewModel.filtered.isEmpty {
                IllustratedEmptyState(
                    mascot: DogMascot(size: 120),
                    title: viewModel.contacts.isEmpty ? "No Contacts Yet" : "No Matches",
                    message: viewModel.contacts.isEmpty
                        ? "Add hiring managers, recruiters, and referrals to keep your network tight."
                        : "Try a different search or filter.",
                    action: { viewModel.showAddSheet = true },
                    actionLabel: "Add Contact"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: LanditSpacing.md) {
                        ForEach(Array(viewModel.filtered.enumerated()), id: \.element.id) { index, contact in
                            ContactCard(
                                contact: contact,
                                copiedEmail: copiedContactId == contact.id,
                                onCopyEmail: { copyEmail(contact) },
                                onDelete: { Task { await viewModel.deleteContact(contact.id) } },
                                onOpenLinkedIn: { openLinkedIn(contact) }
                            )
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 8)
                            .animation(.easeOut(duration: 0.35).delay(Double(index) * 0.02), value: appeared)
                        }
                    }
                    .padding(LanditSpacing.xl)
                }
            }
        }
        .background(Color.landitBg)
        .task {
            viewModel.setup(store: store)
            viewModel.startObserving()
            withAnimation { appeared = true }
        }
        .onDisappear {
            viewModel.stopObserving()
        }
        .onChange(of: viewModel.searchText) { _, _ in
            viewModel.debouncedSearch()
        }
        .sheet(isPresented: $viewModel.showAddSheet) {
            AddContactSheet { contact in
                Task { await viewModel.saveContact(contact) }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: LanditSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 11)
                    .fill(
                        LinearGradient(
                            colors: [Color.landitPurple, Color.landitBlue],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 44, height: 44)
                    .shadow(color: Color.landitPurple.opacity(0.4), radius: 8, y: 3)
                Image(systemName: "person.2.fill")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Your Network")
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.landitGreen)
                        .frame(width: 5, height: 5)
                    Text("\(viewModel.contacts.count) contact\(viewModel.contacts.count == 1 ? "" : "s") tracked")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }
            Spacer()
            Button {
                viewModel.showAddSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Add Contact")
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .buttonStyle(LanditPrimaryButtonStyle())
        }
        .padding(.horizontal, LanditSpacing.xl)
        .padding(.top, LanditSpacing.xl)
        .padding(.bottom, LanditSpacing.md)
    }

    private func filterChip(_ status: ConnectionStatus?, label: String, tint: Color) -> some View {
        let isSelected = viewModel.connectionFilter == status
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                viewModel.connectionFilter = status
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(isSelected ? Color.white : tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? tint : tint.opacity(0.12))
            .clipShape(Capsule())
            .overlay(
                Capsule().stroke(tint.opacity(isSelected ? 0.0 : 0.3), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func copyEmail(_ contact: Contact) {
        guard let email = contact.email, !email.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(email, forType: .string)
        copiedContactId = contact.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedContactId == contact.id { copiedContactId = nil }
        }
    }

    private func openLinkedIn(_ contact: Contact) {
        guard let urlString = contact.linkedinUrl,
              let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Contact Card

private struct ContactCard: View {
    let contact: Contact
    let copiedEmail: Bool
    let onCopyEmail: () -> Void
    let onDelete: () -> Void
    let onOpenLinkedIn: () -> Void

    @State private var isHovered = false

    private var connectionColor: Color {
        switch contact.connectionStatus {
        case "connected": return .landitGreen
        case "pending": return .landitYellow
        case "referred": return .landitPurple
        default: return .landitTextTertiary
        }
    }

    private var connectionLabel: String {
        switch contact.connectionStatus {
        case "connected": return "Connected"
        case "pending": return "Pending"
        case "referred": return "Referred"
        default: return "No Contact"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.md) {
            // Top row: avatar + info + status
            HStack(alignment: .top, spacing: LanditSpacing.md) {
                ContactAvatar(name: contact.name, size: 52)

                VStack(alignment: .leading, spacing: 2) {
                    Text(contact.name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.landitTextPrimary)
                        .lineLimit(1)
                    if let role = contact.role, !role.isEmpty {
                        Text(role)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.landitTextSecondary)
                            .lineLimit(1)
                    }
                    if let company = contact.company, !company.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "building.2")
                                .font(.system(size: 9))
                            Text(company)
                                .font(.system(size: 11))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Color.landitTextTertiary)
                    }
                }
                Spacer(minLength: 0)
            }

            // Status pill
            HStack(spacing: 4) {
                Circle()
                    .fill(connectionColor)
                    .frame(width: 6, height: 6)
                Text(connectionLabel.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(connectionColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(connectionColor.opacity(0.12))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(connectionColor.opacity(0.3), lineWidth: 1))

            Divider().background(Color.landitBorder.opacity(0.6))

            // Action row
            HStack(spacing: 8) {
                if let email = contact.email, !email.isEmpty {
                    actionButton(
                        icon: copiedEmail ? "checkmark" : "envelope",
                        label: copiedEmail ? "Copied" : "Email",
                        tint: copiedEmail ? .landitGreen : .landitBlue,
                        action: onCopyEmail
                    )
                    .help(email)
                }

                if let url = contact.linkedinUrl, !url.isEmpty {
                    actionButton(
                        icon: "link",
                        label: "LinkedIn",
                        tint: .landitBlue,
                        action: onOpenLinkedIn
                    )
                }

                Spacer()

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.landitRed.opacity(0.8))
                        .frame(width: 26, height: 26)
                        .background(Color.landitRed.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .help("Delete contact")
            }
        }
        .padding(LanditSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .fill(Color.landitCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.md)
                .stroke(
                    LinearGradient(
                        colors: isHovered
                            ? [connectionColor.opacity(0.4), connectionColor.opacity(0.15)]
                            : [Color.landitBorder.opacity(0.6), Color.landitBorder.opacity(0.3)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(isHovered ? 0.25 : 0.12), radius: isHovered ? 10 : 6, y: isHovered ? 3 : 2)
        .scaleEffect(isHovered ? 1.012 : 1.0)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.18)) {
                isHovered = hovering
            }
        }
    }

    private func actionButton(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(0.12))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.3), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Add Contact Sheet

struct AddContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var company = ""
    @State private var role = ""
    @State private var email = ""
    @State private var linkedinUrl = ""
    @State private var phone = ""
    @State private var connectionStatus: ConnectionStatus = .none
    @State private var notes = ""
    var onSave: (Contact) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Header with gradient + avatar preview
            VStack(spacing: LanditSpacing.md) {
                ContactAvatar(name: name.isEmpty ? "?" : name, size: 72)
                    .animation(.easeInOut(duration: 0.25), value: name)
                Text(name.isEmpty ? "New Contact" : name)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Color.landitTextPrimary)
                    .animation(.easeInOut(duration: 0.15), value: name)
                if !role.isEmpty || !company.isEmpty {
                    Text([role, company].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.landitTextSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, LanditSpacing.xl)
            .padding(.bottom, LanditSpacing.lg)
            .background(
                LinearGradient(
                    colors: [Color.landitPurple.opacity(0.15), Color.landitBlue.opacity(0.08), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            Divider().background(Color.landitBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: LanditSpacing.md) {
                    sectionHeader("Identity", icon: "person.text.rectangle")
                    formField("Full Name", icon: "person", text: $name)
                    HStack(spacing: LanditSpacing.sm) {
                        formField("Role", icon: "briefcase", text: $role)
                        formField("Company", icon: "building.2", text: $company)
                    }

                    sectionHeader("Contact", icon: "at")
                    formField("Email", icon: "envelope", text: $email)
                    formField("Phone", icon: "phone", text: $phone)
                    formField("LinkedIn URL", icon: "link", text: $linkedinUrl)

                    sectionHeader("Relationship", icon: "heart")
                    VStack(alignment: .leading, spacing: LanditSpacing.xs) {
                        Text("Connection Status")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.landitTextSecondary)
                        HStack(spacing: 6) {
                            connectionOption(.none, label: "None", tint: .landitTextTertiary)
                            connectionOption(.pending, label: "Pending", tint: .landitYellow)
                            connectionOption(.connected, label: "Connected", tint: .landitGreen)
                            connectionOption(.referred, label: "Referred", tint: .landitPurple)
                        }
                    }

                    sectionHeader("Notes", icon: "note.text")
                    ZStack(alignment: .topLeading) {
                        if notes.isEmpty {
                            Text("How you met, what they care about, warm-intro hooks…")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.landitTextTertiary.opacity(0.7))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $notes)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.landitTextPrimary)
                            .scrollContentBackground(.hidden)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .frame(minHeight: 72)
                    }
                    .background(Color.landitInput)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.landitBorder, lineWidth: 1))
                }
                .padding(LanditSpacing.xl)
            }

            Divider().background(Color.landitBorder)

            // Footer
            HStack {
                Button {
                    dismiss()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.landitTextSecondary)
                        .padding(.horizontal, LanditSpacing.md)
                        .padding(.vertical, LanditSpacing.sm)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    save()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Save Contact")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .buttonStyle(LanditPrimaryButtonStyle())
                .disabled(name.isEmpty)
                .opacity(name.isEmpty ? 0.5 : 1.0)
            }
            .padding(LanditSpacing.lg)
        }
        .frame(width: 520, height: 680)
        .background(Color.landitCard)
    }

    private func sectionHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.8)
            Spacer()
            Rectangle()
                .fill(Color.landitBorder)
                .frame(height: 1)
        }
        .foregroundStyle(Color.landitTextTertiary)
        .padding(.top, LanditSpacing.sm)
    }

    private func formField(_ label: String, icon: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.landitTextSecondary)
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.landitTextTertiary)
                    .frame(width: 14)
                TextField(label, text: text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextPrimary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.landitInput)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.landitBorder, lineWidth: 1))
        }
    }

    private func connectionOption(_ status: ConnectionStatus, label: String, tint: Color) -> some View {
        let isSelected = connectionStatus == status
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                connectionStatus = status
            }
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(isSelected ? .white : tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? tint : tint.opacity(0.12))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(tint.opacity(isSelected ? 0 : 0.3), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func save() {
        var contact = Contact.new(name: name, company: company.isEmpty ? nil : company, role: role.isEmpty ? nil : role)
        contact.email = email.isEmpty ? nil : email
        contact.linkedinUrl = linkedinUrl.isEmpty ? nil : linkedinUrl
        contact.phone = phone.isEmpty ? nil : phone
        contact.connectionStatus = connectionStatus.rawValue
        contact.notes = notes
        onSave(contact)
        dismiss()
    }
}
