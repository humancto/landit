import Foundation
import Testing
@testable import Landit

// MARK: - ATSDetector: Greenhouse

@Test func atsDetectorGreenhouseMainHost() {
    #expect(ATSDetector.detect(urlString: "https://boards.greenhouse.io/acme/jobs/123") == .greenhouse)
}

@Test func atsDetectorGreenhouseJobBoardsHost() {
    #expect(ATSDetector.detect(urlString: "https://job-boards.greenhouse.io/stripe/jobs/456") == .greenhouse)
}

@Test func atsDetectorGreenhouseBaseHost() {
    #expect(ATSDetector.detect(urlString: "https://greenhouse.io/some/path") == .greenhouse)
}

@Test func atsDetectorGreenhouseHasFillScript() {
    #expect(ATSKind.greenhouse.hasFillScript == true)
}

@Test func atsDetectorGreenhouseIsNotHostile() {
    #expect(ATSKind.greenhouse.isHostile == false)
}

@Test func atsDetectorGreenhouseDisplayName() {
    #expect(ATSKind.greenhouse.displayName == "Greenhouse")
}

// MARK: - ATSDetector: Lever

@Test func atsDetectorLeverMainHost() {
    #expect(ATSDetector.detect(urlString: "https://jobs.lever.co/netflix/abc-123") == .lever)
}

@Test func atsDetectorLeverBaseHost() {
    #expect(ATSDetector.detect(urlString: "https://lever.co/apply") == .lever)
}

@Test func atsDetectorLeverHasFillScript() {
    #expect(ATSKind.lever.hasFillScript == true)
}

@Test func atsDetectorLeverIsNotHostile() {
    #expect(ATSKind.lever.isHostile == false)
}

@Test func atsDetectorLeverDisplayName() {
    #expect(ATSKind.lever.displayName == "Lever")
}

// MARK: - ATSDetector: Ashby

@Test func atsDetectorAshbyMainHost() {
    #expect(ATSDetector.detect(urlString: "https://jobs.ashbyhq.com/ramp/position-id") == .ashby)
}

@Test func atsDetectorAshbyBaseHost() {
    #expect(ATSDetector.detect(urlString: "https://ashbyhq.com/careers") == .ashby)
}

@Test func atsDetectorAshbyHasFillScript() {
    #expect(ATSKind.ashby.hasFillScript == true)
}

@Test func atsDetectorAshbyDisplayName() {
    #expect(ATSKind.ashby.displayName == "Ashby")
}

// MARK: - ATSDetector: Workday

@Test func atsDetectorWorkdayMyWorkdayJobs() {
    #expect(ATSDetector.detect(urlString: "https://apple.myworkdayjobs.com/en-US/apple_park_ww_jobs/job/123") == .workday)
}

@Test func atsDetectorWorkdayMyWorkday() {
    #expect(ATSDetector.detect(urlString: "https://wd1.myworkday.com/microsoft/d/inst/1422$159/rel-task/2998") == .workday)
}

@Test func atsDetectorWorkdayMyWorkdaySite() {
    #expect(ATSDetector.detect(urlString: "https://wd5.myworkdaysite.com/recruiting/amazon/amazonjobs") == .workday)
}

@Test func atsDetectorWorkdayIsHostile() {
    #expect(ATSKind.workday.isHostile == true)
}

@Test func atsDetectorWorkdayHasNoFillScript() {
    #expect(ATSKind.workday.hasFillScript == false)
}

@Test func atsDetectorWorkdayDisplayName() {
    #expect(ATSKind.workday.displayName == "Workday")
}

// MARK: - ATSDetector: Workable

@Test func atsDetectorWorkableHost() {
    #expect(ATSDetector.detect(urlString: "https://apply.workable.com/acme-corp/j/ABC123/") == .workable)
}

@Test func atsDetectorWorkableDisplayName() {
    #expect(ATSKind.workable.displayName == "Workable")
}

// MARK: - ATSDetector: SmartRecruiters

@Test func atsDetectorSmartRecruitersHost() {
    #expect(ATSDetector.detect(urlString: "https://jobs.smartrecruiters.com/Google/job-id") == .smartrecruiters)
}

@Test func atsDetectorSmartRecruitersDisplayName() {
    #expect(ATSKind.smartrecruiters.displayName == "SmartRecruiters")
}

// MARK: - ATSDetector: BambooHR

@Test func atsDetectorBambooHRHost() {
    #expect(ATSDetector.detect(urlString: "https://acme.bamboohr.com/careers/42") == .bamboohr)
}

@Test func atsDetectorBambooHRDisplayName() {
    #expect(ATSKind.bamboohr.displayName == "BambooHR")
}

// MARK: - ATSDetector: Jobvite

@Test func atsDetectorJobviteHost() {
    #expect(ATSDetector.detect(urlString: "https://jobs.jobvite.com/company/position") == .jobvite)
}

@Test func atsDetectorJobviteDisplayName() {
    #expect(ATSKind.jobvite.displayName == "Jobvite")
}

// MARK: - ATSDetector: Taleo

@Test func atsDetectorTaleoHost() {
    #expect(ATSDetector.detect(urlString: "https://oracle.taleo.net/careersection/2/jobdetail.ftl?job=123") == .taleo)
}

@Test func atsDetectorTaleoIsHostile() {
    #expect(ATSKind.taleo.isHostile == true)
}

@Test func atsDetectorTaleoDisplayName() {
    #expect(ATSKind.taleo.displayName == "Taleo")
}

// MARK: - ATSDetector: iCIMS

@Test func atsDetectorICIMSHost() {
    #expect(ATSDetector.detect(urlString: "https://careers-acme.icims.com/jobs/1234/engineer/job") == .icims)
}

@Test func atsDetectorICIMSIsHostile() {
    #expect(ATSKind.icims.isHostile == true)
}

@Test func atsDetectorICIMSDisplayName() {
    #expect(ATSKind.icims.displayName == "iCIMS")
}

// MARK: - ATSDetector: Unknown

@Test func atsDetectorUnknownForRandomDomain() {
    #expect(ATSDetector.detect(urlString: "https://careers.acmecorp.com/jobs/swe") == .unknown)
}

@Test func atsDetectorUnknownForCompanyCareerPage() {
    #expect(ATSDetector.detect(urlString: "https://www.stripe.com/jobs/listing/ios-engineer") == .unknown)
}

@Test func atsDetectorRejectsGreenhouseLookalikeHost() {
    #expect(ATSDetector.detect(urlString: "https://greenhouse.io.evil.example/jobs/123") == .unknown)
}

@Test func atsDetectorRejectsLookalikeLeverHost() {
    #expect(ATSDetector.detect(urlString: "https://jobs.lever.co.evil.example/acme/123") == .unknown)
}

@Test func atsDetectorRequiresHTTPSForApplicationExecution() {
    let secureURL = URL(string: "https://boards.greenhouse.io/acme/jobs/123")!
    let insecureURL = URL(string: "http://boards.greenhouse.io/acme/jobs/123")!
    #expect(ATSDetector.isCompatibleApplicationURL(secureURL, with: .greenhouse))
    #expect(!ATSDetector.isCompatibleApplicationURL(insecureURL, with: .greenhouse))
}

@Test func atsDetectorRejectsMismatchedApplicationATS() {
    let url = URL(string: "https://boards.greenhouse.io/acme/jobs/123")!
    #expect(!ATSDetector.isCompatibleApplicationURL(url, with: .lever))
    #expect(!ATSDetector.isCompatibleApplicationURL(url, with: .unknown))
}

@Test func atsDetectorUnknownDisplayName() {
    #expect(ATSKind.unknown.displayName == "Unknown")
}

@Test func atsDetectorUnknownHasNoFillScript() {
    #expect(ATSKind.unknown.hasFillScript == false)
}

@Test func atsDetectorUnknownIsNotHostile() {
    #expect(ATSKind.unknown.isHostile == false)
}

// MARK: - ATSDetector: Invalid URL Handling

@Test func atsDetectorInvalidURLReturnsUnknown() {
    #expect(ATSDetector.detect(urlString: "not a url at all") == .unknown)
}

@Test func atsDetectorEmptyStringReturnsUnknown() {
    #expect(ATSDetector.detect(urlString: "") == .unknown)
}

// MARK: - ATSDetector: URL object overload

@Test func atsDetectorURLOverloadMatchesStringOverload() {
    let urlString = "https://boards.greenhouse.io/stripe/jobs/999"
    let url = URL(string: urlString)!
    #expect(ATSDetector.detect(url: url) == ATSDetector.detect(urlString: urlString))
}

// MARK: - ATSDetector: hasFillScript vs isHostile are mutually exclusive

@Test func atsDetectorFillScriptAndHostileAreMutuallyExclusive() {
    // A hostile ATS should never have a fill script — the comment in the source
    // code explicitly says hostile ATSes must be refused by the Playwright adapter.
    let allCases: [ATSKind] = [
        .greenhouse, .lever, .ashby, .workday, .workable,
        .smartrecruiters, .bamboohr, .jobvite, .taleo, .icims, .lighthouse, .unknown
    ]
    for kind in allCases {
        if kind.isHostile {
            #expect(kind.hasFillScript == false, "Hostile ATS \(kind) should not have a fill script")
        }
    }
}

// MARK: - ATSDetector: Host-level dispatch (no URL construction needed)

@Test func atsDetectorHostPathDispatchGreenhouse() {
    #expect(ATSDetector.detect(host: "boards.greenhouse.io", path: "/acme/jobs/1") == .greenhouse)
}

@Test func atsDetectorHostPathDispatchLever() {
    #expect(ATSDetector.detect(host: "jobs.lever.co", path: "/netflix/abc") == .lever)
}

@Test func atsDetectorHostPathDispatchAshby() {
    #expect(ATSDetector.detect(host: "jobs.ashbyhq.com", path: "/ramp/role") == .ashby)
}

@Test func atsDetectorHostPathDispatchWorkday() {
    #expect(ATSDetector.detect(host: "apple.myworkdayjobs.com", path: "/en-US/jobs/1") == .workday)
}

@Test func atsDetectorHostPathDispatchUnknown() {
    #expect(ATSDetector.detect(host: "acmecorp.com", path: "/jobs") == .unknown)
}
