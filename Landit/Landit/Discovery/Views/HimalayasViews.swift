import SwiftUI

struct HimalayasControls: View {
    @Binding var settings: HimalayasSettings
    let active: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            HStack {
                Toggle("Himalayas", isOn: $settings.enabled)
                    .font(.landitSmall)
                    .foregroundStyle(Color.landitTextPrimary)
                if settings.enabled {
                    Text(active ? "Remote search active" : "Choose Remote or turn on Remote Only")
                        .foregroundStyle(active ? Color.landitGreen : Color.landitTextSecondary)
                }
                Spacer()
                Link("About Himalayas", destination: URL(string: "https://himalayas.app/")!)
                    .foregroundStyle(Color.landitBlue)
            }
            if settings.enabled && active {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: LanditSpacing.md) { filters }
                    VStack(alignment: .leading, spacing: LanditSpacing.sm) { filters }
                }
                HStack {
                    Picker("Per role", selection: $settings.pages) {
                        ForEach(1...3, id: \.self) { value in
                            Text("Up to \(value * 20)").tag(value)
                        }
                    }
                    .frame(width: 160)
                    Toggle("Include in scheduled searches", isOn: $settings.scheduled)
                }
                Text("Only your role and filters go to Himalayas. No key needed. Scheduled searches fetch up to 20 jobs per role. AI scoring and CSV and JSON exports skip these listings.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var filters: some View {
        Picker("Work from", selection: $settings.country) {
            Text("Worldwide only").tag("")
            Divider()
            ForEach(HimalayasSettings.countries, id: \.self) { code in
                Text(HimalayasSettings.displayName(code)).tag(code)
            }
        }
        .frame(width: 220)
        Picker("Level", selection: $settings.seniority) {
            Text("Any level").tag("")
            ForEach(HimalayasSettings.levels, id: \.self) { level in Text(level).tag(level) }
        }
        .frame(width: 150)
        Picker("Sort", selection: $settings.order) {
            ForEach(HimalayasSettings.Order.allCases, id: \.self) { order in Text(order.label).tag(order) }
        }
        .frame(width: 190)
    }
}

struct HimalayasDetailsView: View {
    let application: Application

    var body: some View {
        let details = application.himalayasDetails
        VStack(alignment: .leading, spacing: LanditSpacing.sm) {
            Link(destination: URL(string: "https://himalayas.app/")!) {
                Label("Himalayas", systemImage: "mountain.2.fill")
                    .foregroundStyle(Color.landitBlue)
            }
            if application.isClosedHimalayas() {
                Text("This listing has closed. Your application history is still here.")
            } else {
                if let pay = details["pay"] {
                    Text(pay).foregroundStyle(Color.landitGreen)
                }
                let qualifications = [details["type"], details["level"]].compactMap { $0 }.filter { !$0.isEmpty }
                if !qualifications.isEmpty { Text(qualifications.joined(separator: " · ")) }
                if let places = details["countries"] { Text("Work from \(places)") }
                if let zones = details["zones"] { Text("Time zones · \(zones)") }
                if let expiry = details["expires"].flatMap(Double.init) {
                    Text("Listed until \(Date(timeIntervalSince1970: expiry), style: .date)")
                }
                if let updated = details["updated"].flatMap(Double.init) {
                    Text("Last updated \(Date(timeIntervalSince1970: updated), style: .date)")
                }
            }
        }
        .font(.landitSmall)
        .foregroundStyle(Color.landitTextSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .landitCard()
    }
}

/// Always verify the original listing, including after a restore. Only the
/// provider's current, unmodified application link may leave this view.
struct HimalayasApplyButton: View {
    let application: Application
    @Environment(\.openURL) private var openURL
    @State private var checking = false

    var body: some View {
        Button {
            checking = true
        } label: {
            Label(checking ? "Checking…" : "Apply on Himalayas", systemImage: "arrow.up.right.square")
        }
        .buttonStyle(LanditPrimaryButtonStyle())
        .disabled(checking || application.isClosedHimalayas())
        .task(id: checking) {
            guard checking, let guid = application.url else { return }
            defer { checking = false }
            do {
                let link = try await HimalayasClient.shared.verifiedApplyURL(guid: guid)
                try Task.checkCancellation()
                guard !application.isClosedHimalayas() else { throw HimalayasError.closed }
                openURL(link)
            } catch HimalayasError.closed {
                guard !Task.isCancelled else { return }
                do {
                    try await ApplicationStore.shared.retireHimalayas(closedID: application.id)
                    ToastManager.shared.show("This listing has closed.", style: .error)
                } catch {
                    ToastManager.shared.show("The listing closed but could not be updated locally.", style: .error)
                }
            } catch {
                if !Task.isCancelled {
                    ToastManager.shared.show((error as? HimalayasError ?? .unavailable).localizedDescription, style: .error)
                }
            }
        }
    }
}
