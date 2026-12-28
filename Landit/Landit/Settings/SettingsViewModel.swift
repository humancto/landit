import SwiftUI

@MainActor @Observable
final class SettingsViewModel {
    static let shared = SettingsViewModel()
    // Profile
    var firstName = ""
    var lastName = ""
    var email = ""
    var location = ""
    var currentRole = ""
    var targetRoles = ""
    var skills = ""
    var workAuthorization: WorkAuthorization = .usCitizen

    // API Keys
    var apiKeys: [AIProvider: String] = [:]
    var keyStatuses: [AIProvider: Bool] = [:]
    var keychainStatusLoaded = false

    // Status
    var showSaved = false
    var statusMessage = ""

    func loadProfile() async {
        let store = ProfileStore(database: AppDatabase.shared)
        guard let profile = try? await store.fetch() else {
            ToastManager.shared.show("Couldn’t read your profile", style: .error)
            return
        }
        firstName = profile.firstName
        lastName = profile.lastName
        email = profile.email
        location = profile.location
        currentRole = profile.currentRole
        targetRoles = profile.targetRoles.asLines
        skills = profile.skillsPrimary.asLines
        workAuthorization = profile.workAuth
    }

    func saveProfile() async {
        let store = ProfileStore(database: AppDatabase.shared)
        showSaved = false
        guard var profile = try? await store.fetch() else {
            ToastManager.shared.show("Couldn’t read your profile. Your edits are still here.", style: .error)
            return
        }
        let oldRoles = profile.targetRoles.asLines
        profile.firstName = firstName
        profile.lastName = lastName
        profile.email = email
        profile.location = location
        profile.currentRole = currentRole
        profile.targetRoles = JSONStringArray(fromLines: targetRoles)
        profile.skillsPrimary = JSONStringArray(fromLines: skills)
        profile.workAuthorization = workAuthorization.rawValue
        do {
            try await store.save(profile)
            let search = SourcesConfigViewModel.shared
            if profile.searchQueries.value.isEmpty, search.searchQueries == oldRoles,
               search.roleDraft.isEmpty, !search.isRunning {
                search.searchQueries = profile.targetRoles.asLines
            }
        } catch {
            ToastManager.shared.show("Failed to save profile", style: .error)
            return
        }
        showSaved = true
        Task { try? await Task.sleep(for: .seconds(2)); showSaved = false }
    }

    func loadKeyStatuses(
        from keychain: any KeychainServiceProtocol = KeychainService(
            operationPrompt: "Landit is checking which providers have a saved key in your macOS Keychain."
        ),
        defaults: UserDefaults = .standard
    ) {
        // Keep only the presence flag. Secure fields hold newly typed drafts only.
        apiKeys.removeAll()
        for provider in AIProvider.cloudProviders {
            do {
                let present = try keychain.getAPIKey(for: provider)?.isEmpty == false
                keyStatuses[provider] = present
                KeychainService.setProviderConfigured(provider, configured: present, defaults: defaults)
            } catch {
                // Denied access does not imply the saved key is absent.
                keyStatuses[provider] = nil
            }
        }
        keychainStatusLoaded = true
    }

    func saveKey(for provider: AIProvider) {
        let key = (apiKeys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        let keychain = KeychainService(
            operationPrompt: KeychainService.operationPrompt(for: provider, action: "saving")
        )
        do {
            try keychain.setAPIKey(key, for: provider)
            apiKeys[provider] = nil
            keyStatuses[provider] = true
            KeychainService.setProviderConfigured(provider, configured: true)
            Task { await ModelRegistryService.shared.fetchModels(for: provider, apiKey: key) }
            showSaved = true
            Task { try? await Task.sleep(for: .seconds(2)); showSaved = false }
        } catch {
            ToastManager.shared.show("Could not save the \(provider.displayName) key.", style: .error)
        }
    }

    func removeKey(for provider: AIProvider, from keychain: (any KeychainServiceProtocol)? = nil,
                   defaults: UserDefaults = .standard) {
        let storage = keychain ?? KeychainService(
            operationPrompt: "Landit is removing the \(provider.displayName) key you asked it to clear."
        )
        do {
            try storage.deleteAPIKey(for: provider)
            // Older installations may still have an entry under the legacy service.
            guard try storage.getAPIKey(for: provider) == nil else {
                ToastManager.shared.show("A key is still saved in Keychain.", style: .error)
                return
            }
            apiKeys[provider] = nil
            keyStatuses[provider] = false
            KeychainService.setProviderConfigured(provider, configured: false, defaults: defaults)
        } catch {
            ToastManager.shared.show("Could not verify removal of the saved key.", style: .error)
        }
    }

    func exportJSON() async {
        let exporter = DataExporter(db: AppDatabase.shared)
        guard let export = try? await exporter.prepareJSONExport() else {
            statusMessage = "Export failed."
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "landit-export.json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try export.data.write(to: url, options: .atomic)
                if export.exceedsImportLimit {
                    statusMessage = "JSON saved. This file exceeds the import limit. Create a database backup to restore all records."
                    ToastManager.shared.show(statusMessage, style: .warning)
                } else {
                    statusMessage = "Exported successfully."
                    ToastManager.shared.show("Data exported to \(url.lastPathComponent)", style: .success)
                }
            } catch {
                ToastManager.shared.show("Couldn't save file — check disk space or permissions", style: .error)
            }
        }
    }

    func exportCSV() async {
        let exporter = DataExporter(db: AppDatabase.shared)
        let data: Data
        do {
            data = try await exporter.exportCSV()
        } catch {
            ToastManager.shared.show("Couldn't prepare CSV export", style: .error)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "landit-applications.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                statusMessage = "Exported CSV successfully."
                ToastManager.shared.show("CSV exported to \(url.lastPathComponent)", style: .success)
            } catch {
                ToastManager.shared.show("Couldn't save CSV — check disk space or permissions", style: .error)
            }
        }
    }

    func importJSON() async {
        guard !RestoreCoordinator.shared.isRestoring else {
            ToastManager.shared.show("A restore is in progress", style: .warning)
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            ToastManager.shared.show("Couldn't read that file — it may be damaged or locked", style: .error)
            return
        }
        // Re-check after the open panel: a restore may have started meanwhile.
        guard !RestoreCoordinator.shared.isRestoring else {
            ToastManager.shared.show("A restore is in progress", style: .warning)
            return
        }
        DataSafetyMonitor.shared.isImporting = true
        defer { DataSafetyMonitor.shared.isImporting = false }
        let exporter = DataExporter(db: AppDatabase.shared)
        do {
            let count = try await exporter.importJSON(data)
            statusMessage = "Imported \(count) records."
            ToastManager.shared.show("Imported \(count) records successfully", style: .success)
        } catch DataExporter.ImportError.tooManyRecords(let count) {
            statusMessage = "This file contains \(count) records. Landit imports up to \(DataExporter.maxImportRecords) at a time."
            ToastManager.shared.show(statusMessage, style: .error)
        } catch {
            ToastManager.shared.show("Import failed — the file may be in an unexpected format", style: .error)
        }
    }
}
