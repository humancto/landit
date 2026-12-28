import Testing
@testable import Landit

// MARK: - JobDeduplicator: URL Deduplication

@Test func deduplicatorEmptyInputReturnsEmpty() {
    let dedup = JobDeduplicator()
    #expect(dedup.deduplicate([]).isEmpty)
}

@Test func deduplicatorSingleJobPassesThrough() {
    let dedup = JobDeduplicator()
    let job = makeDeduplicatorJob(id: "1", title: "Engineer", company: "ACME",
                                  url: "https://acme.com/1", applyUrl: "https://acme.com/1")
    let result = dedup.deduplicate([job])
    #expect(result.count == 1)
    #expect(result[0].id == "1")
}

@Test func deduplicatorIdenticalURLCollapses() {
    let dedup = JobDeduplicator()
    let url = "https://boards.greenhouse.io/stripe/jobs/999"
    let jobs = [
        makeDeduplicatorJob(id: "a", title: "SWE", company: "Stripe", url: url, applyUrl: url),
        makeDeduplicatorJob(id: "b", title: "SWE", company: "Stripe", url: url, applyUrl: url),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorDifferentURLsDontCollapse() {
    let dedup = JobDeduplicator()
    let jobs = [
        makeDeduplicatorJob(id: "a", title: "SWE", company: "Stripe",
                            url: "https://boards.greenhouse.io/stripe/jobs/1",
                            applyUrl: "https://boards.greenhouse.io/stripe/jobs/1"),
        makeDeduplicatorJob(id: "b", title: "SWE", company: "Stripe",
                            url: "https://boards.greenhouse.io/stripe/jobs/2",
                            applyUrl: "https://boards.greenhouse.io/stripe/jobs/2"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 2)
}

// MARK: - JobDeduplicator: Tracking Param Stripping

@Test func deduplicatorStripsUTMParams() {
    let dedup = JobDeduplicator()
    let base = "https://metacareers.com/job/abc"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "PM", company: "Meta",
                            url: "\(base)?utm_source=indeed&utm_campaign=spring",
                            applyUrl: "\(base)?utm_source=indeed"),
        makeDeduplicatorJob(id: "2", title: "PM", company: "Meta",
                            url: base, applyUrl: base),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorStripsGHSrcParam() {
    let dedup = JobDeduplicator()
    let base = "https://boards.greenhouse.io/stripe/jobs/12345"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "Engineer", company: "Stripe",
                            url: "\(base)?gh_src=linkedin", applyUrl: "\(base)?gh_src=linkedin"),
        makeDeduplicatorJob(id: "2", title: "Engineer", company: "Stripe",
                            url: base, applyUrl: base),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorStripsLeverSourceParam() {
    let dedup = JobDeduplicator()
    let base = "https://jobs.lever.co/netflix/abc-def"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "Data Scientist", company: "Netflix",
                            url: "\(base)?lever_source=indeed",
                            applyUrl: "\(base)?lever_source=indeed"),
        makeDeduplicatorJob(id: "2", title: "Data Scientist", company: "Netflix",
                            url: base, applyUrl: base),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorStripsRefAndSourceParams() {
    let dedup = JobDeduplicator()
    let base = "https://example.com/job/99"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "PM", company: "ACME",
                            url: "\(base)?ref=homepage&source=organic", applyUrl: "\(base)?ref=homepage"),
        makeDeduplicatorJob(id: "2", title: "PM", company: "ACME",
                            url: base, applyUrl: base),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorStripsTrailingSlash() {
    let dedup = JobDeduplicator()
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "SWE", company: "ACME",
                            url: "https://acme.com/job/1/", applyUrl: "https://acme.com/job/1/"),
        makeDeduplicatorJob(id: "2", title: "SWE", company: "ACME",
                            url: "https://acme.com/job/1", applyUrl: "https://acme.com/job/1"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

// MARK: - JobDeduplicator: applyUrl vs url cross-deduplication

@Test func deduplicatorCollapsesByApplyUrlCrossMatchingURL() {
    // Job 1: applyUrl = X; Job 2: url = X — same actual posting
    let dedup = JobDeduplicator()
    let shared = "https://boards.greenhouse.io/stripe/jobs/789"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "Eng", company: "Stripe",
                            url: "https://linkedin.com/jobs/view/42", applyUrl: shared),
        makeDeduplicatorJob(id: "2", title: "Eng", company: "Stripe",
                            url: shared, applyUrl: shared),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

// MARK: - JobDeduplicator: Short Title Behavior (fuzzy dedup disabled)

@Test func deduplicatorShortTitleDifferentURLsKeepsBoth() {
    // "Software Engineer" is 2 words — below fuzzyDedupMinWords (4). Must NOT collapse.
    let dedup = JobDeduplicator()
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "Software Engineer", company: "Google",
                            url: "https://indeed.com/a", applyUrl: "https://careers.google.com/1"),
        makeDeduplicatorJob(id: "2", title: "Software Engineer", company: "Google",
                            url: "https://linkedin.com/b", applyUrl: nil),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 2)
}

@Test func deduplicatorThreeWordTitleDifferentURLsKeepsBoth() {
    // 3 meaningful words — still below threshold
    let dedup = JobDeduplicator()
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "iOS Software Engineer", company: "Apple",
                            url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeDeduplicatorJob(id: "2", title: "iOS Software Engineer", company: "Apple",
                            url: "https://b.com/2", applyUrl: "https://b.com/2"),
    ]
    let result = dedup.deduplicate(jobs)
    // 3 words after filler removal ("ios", "software", "engineer") → below min → no fuzzy collapse
    #expect(result.count == 2)
}

// MARK: - JobDeduplicator: Long Title Fuzzy Deduplication

@Test func deduplicatorLongIdenticalTitleSameCompanyCollapses() {
    let dedup = JobDeduplicator()
    let title = "Senior Staff Machine Learning Engineer Infrastructure Platform"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: title, company: "Google",
                            url: "https://indeed.com/a", applyUrl: "https://indeed.com/a"),
        makeDeduplicatorJob(id: "2", title: title, company: "Google",
                            url: "https://linkedin.com/b", applyUrl: "https://linkedin.com/b"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorLongTitleDifferentCompanyKeepsBoth() {
    let dedup = JobDeduplicator()
    let title = "Senior Staff Machine Learning Engineer Infrastructure Platform"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: title, company: "Google",
                            url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeDeduplicatorJob(id: "2", title: title, company: "Meta",
                            url: "https://b.com/2", applyUrl: "https://b.com/2"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 2)
}

@Test func deduplicatorLevelIndicatorsPreventCollapse() {
    // "Senior" vs "Staff" are meaningful level differences — must NOT collapse
    let dedup = JobDeduplicator()
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "Senior Backend Platform Engineer Infrastructure",
                            company: "Stripe",
                            url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeDeduplicatorJob(id: "2", title: "Staff Backend Platform Engineer Infrastructure",
                            company: "Stripe",
                            url: "https://b.com/2", applyUrl: "https://b.com/2"),
    ]
    // Jaccard between {"senior","backend","platform","engineer","infrastructure"} and
    // {"staff","backend","platform","engineer","infrastructure"}: intersection=4, union=6
    // similarity = 4/6 ≈ 0.667 < 0.85 → should NOT collapse
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 2)
}

// MARK: - JobDeduplicator: Company Alias Normalization

@Test func deduplicatorFacebookAndMetaAliased() {
    let dedup = JobDeduplicator()
    let title = "Senior Product Engineer Growth Platform Experience"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: title, company: "Facebook",
                            url: "https://same.url/job", applyUrl: "https://same.url/job"),
        makeDeduplicatorJob(id: "2", title: title, company: "Meta Platforms Inc",
                            url: "https://same.url/job", applyUrl: "https://same.url/job"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorGoogleAndAlphabetAliased() {
    let dedup = JobDeduplicator()
    let title = "Senior Staff Software Engineer Infrastructure Platform Global"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: title, company: "Google",
                            url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeDeduplicatorJob(id: "2", title: title, company: "Alphabet Inc",
                            url: "https://b.com/2", applyUrl: "https://b.com/2"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorAmazonAndAWSAliased() {
    let dedup = JobDeduplicator()
    let title = "Senior Principal Data Engineering Platform Infrastructure Services"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: title, company: "Amazon Web Services",
                            url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeDeduplicatorJob(id: "2", title: title, company: "AWS",
                            url: "https://b.com/2", applyUrl: "https://b.com/2"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorTwitterAndXAliased() {
    let dedup = JobDeduplicator()
    let title = "Senior iOS Mobile Engineer Platform Consumer Products"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: title, company: "Twitter",
                            url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeDeduplicatorJob(id: "2", title: title, company: "X Corp",
                            url: "https://b.com/2", applyUrl: "https://b.com/2"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

@Test func deduplicatorDifferentUnknownCompaniesNotAliased() {
    let dedup = JobDeduplicator()
    let title = "Senior Principal Staff Engineer Infrastructure Platform Services"
    let jobs = [
        makeDeduplicatorJob(id: "1", title: title, company: "Acme Corp",
                            url: "https://a.com/1", applyUrl: "https://a.com/1"),
        makeDeduplicatorJob(id: "2", title: title, company: "Widget Inc",
                            url: "https://b.com/2", applyUrl: "https://b.com/2"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 2)
}

// MARK: - JobDeduplicator: Platform Priority (tie-breaking)

@Test func deduplicatorLinkedInBeatsIndeedOnURLCollision() {
    let dedup = JobDeduplicator()
    let url = "https://careers.google.com/jobs/42"
    let jobs = [
        // Indeed listed first in array, but LinkedIn should win after sorting by priority
        makeDeduplicatorJob(id: "indeed_1", title: "SWE", company: "Google",
                            url: url, applyUrl: url, platform: "jobspy_indeed"),
        makeDeduplicatorJob(id: "li_1", title: "SWE", company: "Google",
                            url: url, applyUrl: url, platform: "jobspy_linkedin"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
    #expect(result[0].platform == "jobspy_linkedin")
}

@Test func deduplicatorGreenhouseBeatsAdzunaOnURLCollision() {
    let dedup = JobDeduplicator()
    let url = "https://boards.greenhouse.io/stripe/jobs/999"
    let jobs = [
        makeDeduplicatorJob(id: "adzuna_1", title: "Backend Engineer", company: "Stripe",
                            url: url, applyUrl: url, platform: "adzuna"),
        makeDeduplicatorJob(id: "gh_1", title: "Backend Engineer", company: "Stripe",
                            url: url, applyUrl: url, platform: "greenhouse"),
    ]
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
    #expect(result[0].platform == "greenhouse")
}

// MARK: - JobDeduplicator: Large batch correctness

@Test func deduplicatorHandlesHundredDistinctJobs() {
    let dedup = JobDeduplicator()
    let jobs = (0..<100).map { i in
        makeDeduplicatorJob(id: "job_\(i)", title: "Engineer \(i)", company: "Company \(i)",
                            url: "https://example.com/job/\(i)",
                            applyUrl: "https://example.com/job/\(i)")
    }
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 100)
}

@Test func deduplicatorHandlesAllDuplicates() {
    let dedup = JobDeduplicator()
    let url = "https://acme.com/job/1"
    let jobs = (0..<10).map { i in
        makeDeduplicatorJob(id: "dup_\(i)", title: "SWE", company: "ACME",
                            url: url, applyUrl: url)
    }
    let result = dedup.deduplicate(jobs)
    #expect(result.count == 1)
}

// MARK: - JobDeduplicator: Nil URL handling

@Test func deduplicatorNilURLsDontCrossCollide() {
    // Two jobs with nil urls and different ids should both survive (no URL to match on)
    let dedup = JobDeduplicator()
    let jobs = [
        makeDeduplicatorJob(id: "1", title: "SWE", company: "ACME", url: nil, applyUrl: nil),
        makeDeduplicatorJob(id: "2", title: "PM", company: "ACME", url: nil, applyUrl: nil),
    ]
    let result = dedup.deduplicate(jobs)
    // No URL dedup can fire; titles are short (< fuzzyDedupMinWords) → both survive
    #expect(result.count == 2)
}

// MARK: - Helpers

private func makeDeduplicatorJob(
    id: String,
    title: String,
    company: String,
    location: String? = nil,
    url: String? = nil,
    applyUrl: String? = nil,
    platform: String = "test"
) -> DiscoveredJob {
    DiscoveredJob(
        id: id, title: title, company: company, location: location,
        url: url, applyUrl: applyUrl, platform: platform,
        description: "", department: "", metadata: [:]
    )
}
