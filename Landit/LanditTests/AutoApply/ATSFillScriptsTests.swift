import Testing
@testable import Landit

@Test func atsFillScriptsExistOnlyForMaintainedATSes() {
    let answers = "{\"firstName\":\"Jane\",\"email\":\"jane@example.com\"}"
    #expect(ATSFillScripts.script(for: .greenhouse, answersJSON: answers) != nil)
    #expect(ATSFillScripts.script(for: .lever, answersJSON: answers) != nil)
    #expect(ATSFillScripts.script(for: .ashby, answersJSON: answers) != nil)
    #expect(ATSFillScripts.script(for: .workday, answersJSON: answers) == nil)
}

@Test func atsFillScriptsAreVisibleReviewOnlyAndReportFields() {
    let script = ATSFillScripts.script(
        for: .greenhouse,
        answersJSON: "{\"firstName\":\"Jane\",\"email\":\"jane@example.com\"}"
    )!

    #expect(script.contains("window.__landitFilledFields"))
    #expect(script.contains("window.__landitSkippedFields"))
    #expect(script.contains("filled_fields"))
    #expect(script.contains("skipped_fields"))
    #expect(!script.contains("submit()"))
    #expect(!script.contains("clickSubmit"))
}

@Test func atsFillScriptsHandleSelectElementsWithoutOverwriting() {
    let script = ATSFillScripts.script(
        for: .lever,
        answersJSON: "{\"referralSource\":\"Company website\"}"
    )!

    #expect(script.contains("el.tagName === 'SELECT'"))
    #expect(script.contains("option_not_found"))
    #expect(script.contains("already_filled"))
}
