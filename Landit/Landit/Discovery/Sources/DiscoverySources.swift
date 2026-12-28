import Foundation

/// The same switches govern foreground and background discovery. Scheduling
/// an existing profile must not start sharing it with a new provider.
struct DiscoverySources: Sendable, Equatable {
    var himalayas: HimalayasSettings
    var jobSpy: Bool

    init(defaults: UserDefaults = .standard) {
        himalayas = HimalayasSettings(defaults: defaults)
        jobSpy = defaults.bool(forKey: "landit.jobspy.enabled")
    }

    func save(to defaults: UserDefaults = .standard) {
        himalayas.save(to: defaults)
        defaults.set(jobSpy, forKey: "landit.jobspy.enabled")
    }

    func jobSpyReady(probe: () async -> Bool = { await JobSpySource.isAvailable() }) async -> Bool {
        guard jobSpy else { return false }
        return await probe()
    }

    func usesNativeSources(config: DiscoveryConfig, scheduled: Bool, jobSpyReady: Bool) -> Bool {
        if jobSpy && jobSpyReady { return false }
        // A mixed search still needs city results, even when Himalayas
        // handles its remote portion.
        return !himalayas.active(for: config, scheduled: scheduled) || (!config.remoteOnly && config.locations.contains {
            let location = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return !location.isEmpty && location.lowercased() != "remote"
        })
    }

    /// API-key sources are separately configured additions. In particular, an
    /// exhausted free quota never turns into a paid request.
    func keyless(config: DiscoveryConfig, scheduled: Bool, jobSpyReady: Bool) -> [JobSource] {
        var sources: [JobSource] = []
        if himalayas.active(for: config, scheduled: scheduled) {
            sources.append(HimalayasSource(settings: himalayas, scheduled: scheduled))
        }
        if jobSpy && jobSpyReady { sources.append(JobSpySource()) }
        if usesNativeSources(config: config, scheduled: scheduled, jobSpyReady: jobSpyReady) {
            sources.append(IndeedSource())
            sources.append(LinkedInSource())
        }
        sources.append(RemoteOKSource())
        sources.append(HackerNewsSource())
        if !config.greenhouseSlugs.isEmpty { sources.append(GreenhouseSource()) }
        if !config.leverSlugs.isEmpty { sources.append(LeverSource()) }
        if !config.ashbySlugs.isEmpty { sources.append(AshbySource()) }
        if !config.customCareerPages.isEmpty { sources.append(CareerPageSource()) }
        return sources
    }
}
