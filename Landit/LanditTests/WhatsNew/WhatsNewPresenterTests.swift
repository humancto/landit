import Foundation
import Testing
@testable import Landit

private let notes233 = ReleaseNotes(
    version: "2.3.3",
    date: "2026-08-14",
    sections: [ReleaseNotes.Section(title: "Added", items: ["Thing."])]
)

private func makeDefaults() -> (UserDefaults, String) {
    let suite = "landit.tests.whatsnew.\(UUID().uuidString)"
    return (UserDefaults(suiteName: suite)!, suite)
}

// MARK: - Policy

@Test func whatsNewPolicyShowsForExistingUserUpdatingFromPreFeatureBuild() {
    #expect(WhatsNewPolicy.decide(currentVersion: "2.3.3", lastSeenVersion: nil, isOnboardingComplete: true, notes: notes233) == .show)
}

@Test func whatsNewPolicyShowsAfterVersionChange() {
    #expect(WhatsNewPolicy.decide(currentVersion: "2.3.3", lastSeenVersion: "2.3.2", isOnboardingComplete: true, notes: notes233) == .show)
}

@Test func whatsNewPolicySkipsWhenAlreadySeen() {
    #expect(WhatsNewPolicy.decide(currentVersion: "2.3.3", lastSeenVersion: "2.3.3", isOnboardingComplete: true, notes: notes233) == .skip)
}

@Test func whatsNewPolicyRecordsSilentlyOnFreshInstall() {
    #expect(WhatsNewPolicy.decide(currentVersion: "2.3.3", lastSeenVersion: nil, isOnboardingComplete: false, notes: notes233) == .recordSilently)
}

@Test func whatsNewPolicySkipsWithoutBundleVersion() {
    #expect(WhatsNewPolicy.decide(currentVersion: nil, lastSeenVersion: nil, isOnboardingComplete: true, notes: notes233) == .skip)
    #expect(WhatsNewPolicy.decide(currentVersion: "", lastSeenVersion: nil, isOnboardingComplete: true, notes: notes233) == .skip)
}

@Test func whatsNewPolicyNeverShowsStaleOrEmptyNotes() {
    #expect(WhatsNewPolicy.decide(currentVersion: "2.3.4", lastSeenVersion: "2.3.3", isOnboardingComplete: true, notes: notes233) == .recordSilently)
    #expect(WhatsNewPolicy.decide(currentVersion: "2.3.3", lastSeenVersion: "2.3.2", isOnboardingComplete: true, notes: nil) == .recordSilently)
    let empty = ReleaseNotes(version: "2.3.3", date: nil, sections: [])
    #expect(WhatsNewPolicy.decide(currentVersion: "2.3.3", lastSeenVersion: "2.3.2", isOnboardingComplete: true, notes: empty) == .recordSilently)
}

// MARK: - Presenter

@MainActor
@Test func whatsNewPresenterShowsExactlyOnceAcrossLaunches() {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("2.3.2", forKey: UserDefaultsKey.lastSeenWhatsNewVersion)

    let firstLaunch = WhatsNewPresenter(defaults: defaults, currentVersion: "2.3.3", notes: notes233, isOnboardingComplete: true)
    #expect(firstLaunch.isPending)
    // Not persisted until the user dismisses: quitting with the sheet open shows it again.
    #expect(defaults.string(forKey: UserDefaultsKey.lastSeenWhatsNewVersion) == "2.3.2")

    firstLaunch.dismiss()
    #expect(!firstLaunch.isPending)
    #expect(defaults.string(forKey: UserDefaultsKey.lastSeenWhatsNewVersion) == "2.3.3")

    let secondLaunch = WhatsNewPresenter(defaults: defaults, currentVersion: "2.3.3", notes: notes233, isOnboardingComplete: true)
    #expect(!secondLaunch.isPending)
}

@MainActor
@Test func whatsNewPresenterFreshInstallRecordsVersionWithoutShowing() {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let presenter = WhatsNewPresenter(defaults: defaults, currentVersion: "2.3.3", notes: notes233, isOnboardingComplete: false)
    #expect(!presenter.isPending)
    #expect(defaults.string(forKey: UserDefaultsKey.lastSeenWhatsNewVersion) == "2.3.3")

    // Finishing onboarding and relaunching the same version still shows nothing.
    let relaunch = WhatsNewPresenter(defaults: defaults, currentVersion: "2.3.3", notes: notes233, isOnboardingComplete: true)
    #expect(!relaunch.isPending)
}

@MainActor
@Test func whatsNewPresenterDevBuildNeitherShowsNorWrites() {
    let (defaults, suite) = makeDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let presenter = WhatsNewPresenter(defaults: defaults, currentVersion: nil, notes: notes233, isOnboardingComplete: true)
    #expect(!presenter.isPending)
    presenter.dismiss()
    #expect(defaults.string(forKey: UserDefaultsKey.lastSeenWhatsNewVersion) == nil)
}
