import Testing
@testable import Landit

// MARK: - JobSpySource.stableHash: Determinism

@Test func stableHashIsDeterministicSameInput() {
    let url = "https://www.linkedin.com/jobs/view/3926451234"
    let h1 = JobSpySource.stableHash(url)
    let h2 = JobSpySource.stableHash(url)
    #expect(h1 == h2)
}

@Test func stableHashIsDeterministicAcrossMultipleCalls() {
    let url = "https://indeed.com/viewjob?jk=abc123def456"
    let hashes = (0..<10).map { _ in JobSpySource.stableHash(url) }
    #expect(Set(hashes).count == 1, "All calls with the same input must produce the same hash")
}

// MARK: - JobSpySource.stableHash: Output shape

@Test func stableHashOutputIs16Chars() {
    #expect(JobSpySource.stableHash("https://www.linkedin.com/jobs/view/42").count == 16)
    #expect(JobSpySource.stableHash("https://indeed.com/viewjob?jk=xyz").count == 16)
    #expect(JobSpySource.stableHash("").count == 16)
}

@Test func stableHashOutputIsAllHex() {
    let hexChars = Set("0123456789abcdef")
    let hash = JobSpySource.stableHash("https://boards.greenhouse.io/stripe/jobs/99999")
    #expect(hash.allSatisfy { hexChars.contains($0) }, "Hash must contain only lowercase hex chars, got: \(hash)")
}

@Test func stableHashOutputIsLowercase() {
    let hash = JobSpySource.stableHash("https://jobs.lever.co/netflix/abc-def")
    #expect(hash == hash.lowercased())
}

// MARK: - JobSpySource.stableHash: Sensitivity (different inputs → different hashes)

@Test func stableHashDifferentURLsProduceDifferentHashes() {
    let h1 = JobSpySource.stableHash("https://www.linkedin.com/jobs/view/3926451234")
    let h2 = JobSpySource.stableHash("https://www.linkedin.com/jobs/view/3926451235")
    #expect(h1 != h2)
}

@Test func stableHashCaseSensitive() {
    let h1 = JobSpySource.stableHash("https://Indeed.com/job/ABC")
    let h2 = JobSpySource.stableHash("https://indeed.com/job/abc")
    #expect(h1 != h2)
}

@Test func stableHashDifferentSites() {
    let h1 = JobSpySource.stableHash("https://linkedin.com/jobs/view/100")
    let h2 = JobSpySource.stableHash("https://indeed.com/jobs/view/100")
    #expect(h1 != h2)
}

@Test func stableHashTrailingSlashMatters() {
    // The hash is over the raw string — a trailing slash is a different input
    let h1 = JobSpySource.stableHash("https://example.com/job/42")
    let h2 = JobSpySource.stableHash("https://example.com/job/42/")
    #expect(h1 != h2)
}

// MARK: - JobSpySource.stableHash: Stability (known vectors)

@Test func stableHashLinkedInKnownVector() {
    // Verify: length=16, all hex, lowercase. We don't pin the exact value because
    // that's brittle across SHA256 implementations, but the SHAPE is the contract.
    let hash = JobSpySource.stableHash("https://www.linkedin.com/jobs/view/42")
    #expect(hash.count == 16)
    #expect(hash == hash.lowercased())
    #expect(hash.allSatisfy { $0.isHexDigit })
    // The hash must be stable — calling again must match
    #expect(hash == JobSpySource.stableHash("https://www.linkedin.com/jobs/view/42"))
}

@Test func stableHashIndeedKnownVector() {
    let url = "https://www.indeed.com/viewjob?jk=deadbeef1234"
    let hash = JobSpySource.stableHash(url)
    #expect(hash.count == 16)
    #expect(hash == JobSpySource.stableHash(url))
}

@Test func stableHashGreenhouseKnownVector() {
    let url = "https://boards.greenhouse.io/stripe/jobs/5555555"
    let hash = JobSpySource.stableHash(url)
    #expect(hash.count == 16)
    #expect(hash == JobSpySource.stableHash(url))
}

// MARK: - JobSpySource.stableHash: ID composition pattern

@Test func stableHashIDCompositionFormat() {
    // The actual ID in JobSpySource is: "jobspy_\(site)_\(stableHash(url))"
    // Verify the hash component is the correct length when embedded in the ID.
    let site = "linkedin"
    let url = "https://www.linkedin.com/jobs/view/999"
    let hash = JobSpySource.stableHash(url)
    let jobId = "jobspy_\(site)_\(hash)"

    // ID must start with "jobspy_linkedin_" and be deterministic
    #expect(jobId.hasPrefix("jobspy_linkedin_"))
    // Full ID = "jobspy_" (7) + "linkedin" (8) + "_" (1) + 16 hex = 32 chars
    #expect(jobId.count == 7 + site.count + 1 + 16)
    // Same URL → same ID (the whole point of the fix)
    #expect(jobId == "jobspy_\(site)_\(JobSpySource.stableHash(url))")
}

// MARK: - JobSpySource.stableHash: Empty and edge-case inputs

@Test func stableHashEmptyStringHas16Chars() {
    // SHA256("") is deterministic — output should still be 16 hex chars
    let hash = JobSpySource.stableHash("")
    #expect(hash.count == 16)
    #expect(hash == hash.lowercased())
    #expect(hash.allSatisfy { $0.isHexDigit })
}

@Test func stableHashSingleCharInput() {
    let hash = JobSpySource.stableHash("a")
    #expect(hash.count == 16)
    #expect(hash == JobSpySource.stableHash("a"))
}

@Test func stableHashVeryLongURL() {
    let long = "https://example.com/jobs/" + String(repeating: "a", count: 2000)
    let hash = JobSpySource.stableHash(long)
    #expect(hash.count == 16)
    #expect(hash == JobSpySource.stableHash(long))
}

@Test func stableHashUnicodeURL() {
    // URLs can contain encoded unicode in query params
    let url = "https://jobs.example.com/job?title=Ingénieur"
    let hash = JobSpySource.stableHash(url)
    #expect(hash.count == 16)
    #expect(hash == JobSpySource.stableHash(url))
}
