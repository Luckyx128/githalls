//
//  JiraWidgetSourceTests.swift
//  GitHallsTests
//

import Foundation
import Testing
@testable import GitHalls

@MainActor
struct JiraWidgetSourceTests {
    private let site = URL(string: "https://example.atlassian.net")!

    private func issue(_ key: String, _ category: String) -> JiraIssue {
        JiraIssue(key: key, summary: key, status: category, statusCategory: category, type: "Task", priority: nil,
                  updated: .now)
    }

    @Test func inProgressComesFirstAndDoneOnlyCounts() {
        let sprint = JiraSprint(id: 7, name: "Sprint 42", state: .active, endDate: .now)
        let snapshot = JiraWidgetSource.snapshot(
            issues: [issue("A-1", "new"), issue("A-2", "done"), issue("A-3", "indeterminate"), issue("A-4", "new")],
            sprint: sprint, site: site, now: .now
        )
        #expect(snapshot.issues.map(\.key) == ["A-3", "A-1", "A-4"])
        #expect(snapshot.doneCount == 1)
        #expect(snapshot.totalCount == 4)
        #expect(snapshot.inProgressCount == 1)
        #expect(snapshot.toDoCount == 2)
        #expect(snapshot.sprint?.name == "Sprint 42")
        #expect(snapshot.issues[0].url == "https://example.atlassian.net/browse/A-3")
        #expect(snapshot.homeURL == "https://example.atlassian.net/jira/your-work")
    }

    @Test func withoutASprintThereIsNothingToCountAgainst() {
        let snapshot = JiraWidgetSource.snapshot(
            issues: [issue("A-1", "new"), issue("A-2", "indeterminate")], sprint: nil, site: site, now: .now
        )
        #expect(snapshot.sprint == nil)
        #expect(snapshot.doneCount == 0)
        #expect(snapshot.totalCount == 2)
    }

    @Test func theListStopsButTheCountsDoNot() {
        let many = (1...20).map { issue("A-\($0)", "new") }
        let snapshot = JiraWidgetSource.snapshot(issues: many, sprint: nil, site: site, now: .now)
        #expect(snapshot.issues.count == JiraWidgetSource.issueLimit)
        #expect(snapshot.totalCount == 20)
    }

    @Test func onlyOneActiveSprintIsAnAnswer() {
        let active = JiraSprint(id: 1, name: "A", state: .active)
        let other = JiraSprint(id: 2, name: "B", state: .active)
        let future = JiraSprint(id: 3, name: "C", state: .future)
        #expect(JiraWidgetSource.onlyActive([future, active])?.id == 1)
        #expect(JiraWidgetSource.onlyActive([active, other]) == nil)
        #expect(JiraWidgetSource.onlyActive([future]) == nil)
    }

    @Test func daysLeftCountsCalendarDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 23)))
        let end = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 1)))
        let sprint = JiraWidgetSnapshot.Sprint(name: "S", endDate: end)
        #expect(sprint.daysLeft(from: now, calendar: calendar) == 3)
        #expect(sprint.daysLeft(from: end, calendar: calendar) == 0)
        #expect(JiraWidgetSnapshot.Sprint(name: "S", endDate: nil).daysLeft(from: now) == nil)
    }
}
