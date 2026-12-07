//
//  WidgetSharedTests.swift
//  GitHallsTests
//

import Foundation
import Testing
@testable import GitHalls

struct WidgetLinkTests {
    @Test func aRepositoryLinkCarriesItsPathBack() {
        let path = "/Users/me/Projetos Ambiensys/sigraweb2.0"
        let url = WidgetLink.openRepository(path)
        #expect(url.scheme == "githalls")
        #expect(WidgetLink.action(for: url) == .openRepository(path: path))
    }

    @Test func readsTheClockifyLinks() {
        #expect(WidgetLink.action(for: WidgetLink.showClockify) == .showClockify)
        #expect(WidgetLink.action(for: WidgetLink.stopTimer) == .stopTimer)
    }

    @Test func readsThePullRequestLinks() {
        #expect(WidgetLink.action(for: WidgetLink.showPullRequests()) == .showPullRequests(nil))
        #expect(WidgetLink.action(for: WidgetLink.showPullRequests(.mine)) == .showPullRequests(.mine))
        #expect(WidgetLink.action(for: WidgetLink.showPullRequests(.toReview)) == .showPullRequests(.toReview))
        // A list this version does not know still opens the section.
        #expect(WidgetLink.action(for: URL(string: "githalls://pulls?list=drafts")!) == .showPullRequests(nil))
    }

    @Test func ignoresOtherLinks() {
        #expect(WidgetLink.action(for: URL(string: "https://open?path=/x")!) == nil)
        #expect(WidgetLink.action(for: URL(string: "githalls://open")!) == nil)
        #expect(WidgetLink.action(for: URL(string: "githalls://elsewhere")!) == nil)
    }
}

struct BranchHeadTests {
    @Test func readsTheBranchFromStatus() {
        let raw = """
        # branch.oid 7939d00bc1752bbfb36fc685f50bad412888a39b
        # branch.head feat/desktop-widgets
        # branch.upstream origin/feat/desktop-widgets
        # branch.ab +2 -0
        1 .M N... 100644 100644 100644 abc abc GitHalls/GitHallsApp.swift
        """
        #expect(WorktreeParser.branchHead(fromStatusV2: raw) == "feat/desktop-widgets")
    }

    @Test func aDetachedHeadHasNoBranch() {
        let raw = """
        # branch.oid 7939d00bc1752bbfb36fc685f50bad412888a39b
        # branch.head (detached)
        """
        #expect(WorktreeParser.branchHead(fromStatusV2: raw) == nil)
    }
}

struct ClockifyTodayTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func entry(_ start: Date, _ end: Date?) -> ClockifyTimeEntry {
        ClockifyTimeEntry(id: UUID().uuidString, description: "", projectID: nil, taskID: nil, tagIDs: [], start: start, end: end)
    }

    @Test func countsFinishedTimeAfterMidnightOnly() {
        let midnight = date(7, 0)
        let entries = [
            entry(date(6, 23), date(7, 0, 30)),   // 30 min fall on today
            entry(date(7, 9), date(7, 10, 15)),   // 75 min
            entry(date(6, 14), date(6, 15)),      // yesterday
            entry(date(7, 11), nil)               // running: the widget counts it
        ]
        #expect(ClockifyViewModel.finishedTime(in: entries, since: midnight) == 105 * 60)
    }

    @Test func theDayTotalTimerStartsBackByWhatWasLogged() {
        let now = date(7, 12)
        let snapshot = ClockifyWidgetSnapshot(
            isConnected: true,
            running: .init(description: "x", projectName: nil, start: date(7, 11)),
            day: date(7, 0), loggedToday: 2 * 3_600, updatedAt: now
        )
        // 11:00 less two hours: at 12:00 the timer reads 3:00.
        #expect(snapshot.totalTimerStart(on: now, calendar: calendar) == date(7, 9))
    }

    @Test func aTimerFromYesterdayCountsFromMidnightAndOldTotalsReset() {
        let now = date(8, 1)
        let snapshot = ClockifyWidgetSnapshot(
            isConnected: true,
            running: .init(description: "x", projectName: nil, start: date(7, 22)),
            day: date(7, 0), loggedToday: 5 * 3_600, updatedAt: date(7, 23)
        )
        #expect(snapshot.logged(on: now, calendar: calendar) == 0)
        #expect(snapshot.totalTimerStart(on: now, calendar: calendar) == date(8, 0))
    }

    @Test func contentIgnoresWhenItWasWritten() {
        let a = ClockifyWidgetSnapshot(isConnected: true, running: nil, day: date(7, 0), loggedToday: 60, updatedAt: date(7, 9))
        var b = a
        b.updatedAt = date(7, 10)
        #expect(a.content == b.content)
        b.loggedToday = 120
        #expect(a.content != b.content)
    }
}
