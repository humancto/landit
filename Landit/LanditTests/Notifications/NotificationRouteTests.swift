import Foundation
import Testing
@testable import Landit

@Suite("Notification routing")
struct NotificationRouteTests {
    @Test func weeklyReviewActionOpensSheet() {
        let route = NotificationManager.route(section: "dashboard", action: "weeklyReview")
        #expect(route.section == .dashboard)
        #expect(route.opensWeeklyReview)
    }

    @Test func missingOrUnknownActionDoesNotOpenSheet() {
        #expect(!NotificationManager.route(section: "dashboard", action: nil).opensWeeklyReview)
        #expect(!NotificationManager.route(section: "dashboard", action: "somethingElse").opensWeeklyReview)
    }

    @Test func existingSectionNamesUnchanged() {
        #expect(NotificationManager.route(section: "Follow-ups", action: nil).section == .followUps)
        #expect(NotificationManager.route(section: "jobs", action: nil).section == .jobs)
        #expect(NotificationManager.route(section: "upcoming", action: nil).section == .upcoming)
        #expect(NotificationManager.route(section: "Dashboard", action: nil).section == .dashboard)
    }

    @Test func legacyNamesMapToDocuments() {
        for name in ["resume", "Cover Letter", "notes", "AI Analysis"] {
            #expect(NotificationManager.route(section: name, action: nil).section == .documents)
        }
    }

    @Test func unknownOrMissingSection() {
        #expect(NotificationManager.route(section: "nope", action: nil) == NotificationRoute(section: nil, opensWeeklyReview: false))
        #expect(NotificationManager.route(section: nil, action: nil).section == nil)
    }

    // One routing test per notification category, using the payload actually sent.

    @Test func followUpNotificationRoutesToFollowUps() {
        let info = NotificationManager.followUpUserInfo(applicationId: "abc")
        #expect(NotificationManager.route(section: info["section"], action: nil).section == .followUps)
        #expect(info["applicationId"] == "abc")
    }

    @Test func ghostNotificationRoutesToFollowUps() {
        let info = NotificationManager.ghostUserInfo
        #expect(NotificationManager.route(section: info["section"], action: nil).section == .followUps)
    }

    @Test func interviewReminderRoutesToUpcoming() {
        let info = NotificationManager.interviewUserInfo
        #expect(NotificationManager.route(section: info["section"], action: nil).section == .upcoming)
    }

    @Test func weeklyReviewRoutesToDashboardAndOpensSheet() {
        let info = WeeklyReviewSchedule.userInfo
        let route = NotificationManager.route(section: info["section"], action: info[WeeklyReviewSchedule.actionKey])
        #expect(route.section == .dashboard)
        #expect(route.opensWeeklyReview)
    }
}
