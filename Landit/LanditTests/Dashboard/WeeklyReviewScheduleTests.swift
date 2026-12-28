import Foundation
import Testing
@testable import Landit

@Suite("Weekly review schedule")
struct WeeklyReviewScheduleTests {
    private func calendar(_ id: Calendar.Identifier = .gregorian, zone: String = "UTC") throws -> Calendar {
        var calendar = Calendar(identifier: id)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        return calendar
    }

    /// 2026-10-<day> at hh:mm UTC.
    private func october(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        // 2026-10-01 00:00 UTC
        Date(timeIntervalSince1970: 1_790_812_800 + Double(day - 1) * 86_400 + Double(hour) * 3600 + Double(minute) * 60)
    }

    @Test func triggerComponentsAreSundaySixPmWithoutCalendarOrZone() {
        let components = WeeklyReviewSchedule.triggerComponents()
        #expect(components == DateComponents(hour: 18, minute: 0, weekday: 1))
        #expect(components.calendar == nil)
        #expect(components.timeZone == nil)
    }

    @Test func nextFireFromMidweek() throws {
        let cal = try calendar()
        #expect(WeeklyReviewSchedule.nextFireDate(after: october(7, 9), calendar: cal) == october(11, 18))
    }

    @Test func sundayJustBeforeFiresSameDay() throws {
        let cal = try calendar()
        #expect(WeeklyReviewSchedule.nextFireDate(after: october(11, 17, 59), calendar: cal) == october(11, 18))
    }

    @Test func sundayAtSixFiresNextWeek() throws {
        let cal = try calendar()
        #expect(WeeklyReviewSchedule.nextFireDate(after: october(11, 18), calendar: cal) == october(18, 18))
    }

    @Test func mondayFiresSixDaysLater() throws {
        let cal = try calendar()
        #expect(WeeklyReviewSchedule.nextFireDate(after: october(12, 18), calendar: cal) == october(18, 18))
    }

    @Test func losAngelesAcrossFallBack() throws {
        let cal = try calendar(zone: "America/Los_Angeles")
        // Sat 2026-10-31 12:00 PDT = 19:00 UTC
        let saturday = october(31, 19)
        // Sun 2026-11-01 18:00 PST = 2026-11-02 02:00 UTC
        let expected = Date(timeIntervalSince1970: 1_793_584_800)
        let fire = try #require(WeeklyReviewSchedule.nextFireDate(after: saturday, calendar: cal))
        #expect(fire == expected)
        let parts = cal.dateComponents([.weekday, .hour, .minute], from: fire)
        #expect(parts.weekday == 1 && parts.hour == 18 && parts.minute == 0)
    }

    @Test func buddhistCalendarMatchesGregorianSunday() throws {
        let buddhist = try calendar(.buddhist)
        #expect(WeeklyReviewSchedule.nextFireDate(after: october(7, 9), calendar: buddhist) == october(11, 18))
    }

    @Test func userInfoRoutesToDashboardAndSheet() {
        let route = NotificationManager.route(
            section: WeeklyReviewSchedule.userInfo["section"],
            action: WeeklyReviewSchedule.userInfo[WeeklyReviewSchedule.actionKey]
        )
        #expect(route == NotificationRoute(section: .dashboard, opensWeeklyReview: true))
    }
}
