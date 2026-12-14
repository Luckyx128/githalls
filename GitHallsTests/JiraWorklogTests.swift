//
//  JiraWorklogTests.swift
//  GitHallsTests
//

import Testing
import Foundation
@testable import GitHalls

@MainActor
struct JiraWorklogTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ start: Date, minutes: Double, issue: String? = "SWEB-1") -> TimesheetEntry {
        TimesheetEntry(issue: issue, note: "work", start: start, end: start.addingTimeInterval(minutes * 60))
    }

    private func worklog(_ start: Date, minutes: Double, label: String = "SWEB-2 old") -> TimesheetSpan {
        TimesheetSpan(start: start, end: start.addingTimeInterval(minutes * 60), label: label)
    }

    @Test func tellsNewRepeatedAndOverlappingTime() {
        let start = Date(timeIntervalSince1970: 1_799_000_000)
        let new = entry(start, minutes: 60)

        #expect(Timesheet.verdict(for: new, worklogs: []) == .send)
        // Back to back is not an overlap.
        #expect(Timesheet.verdict(for: new, worklogs: [worklog(new.end, minutes: 30)]) == .send)
        #expect(Timesheet.verdict(for: new, worklogs: [worklog(start.addingTimeInterval(20), minutes: 60)]) == .alreadyLogged)
        #expect(Timesheet.verdict(for: new, worklogs: [worklog(start.addingTimeInterval(1800), minutes: 60)])
                == .overlaps("SWEB-2 old"))
    }

    @Test func worklogEndsAfterItsLength() {
        let started = Date(timeIntervalSince1970: 1_799_000_000)
        let log = JiraWorklog(id: "1", timeSpentSeconds: 5400, started: started)
        #expect(log.end == started.addingTimeInterval(5400))
        #expect(JiraWorklog(id: "2", timeSpentSeconds: 60).end == nil)
    }

    @Test func addingAWorklogDoesNotMailWatchers() async throws {
        let mock = MockJira { _ in MockReply(json: #"{"id":"10","timeSpentSeconds":3600}"#) }
        let started = Date(timeIntervalSince1970: 1_799_000_000)

        let saved = try await mock.client.addWorklog(key: "SWEB-1", seconds: 3600, started: started, comment: "Kanban")

        #expect(saved.id == "10")
        let sent = try #require(mock.requests.first)
        #expect(sent.method == "POST")
        #expect(sent.path == "/rest/api/3/issue/SWEB-1/worklog")
        #expect(sent.query["notifyUsers"] == "false")
        #expect(sent.json?["timeSpentSeconds"] as? Int == 3600)
        #expect(sent.json?["started"] as? String == JiraClient.timestamp.string(from: started))
    }

    @Test func findsOnlyMyWorklogsInTheRange() async throws {
        let from = Date(timeIntervalSince1970: 1_799_000_000)
        let to = from.addingTimeInterval(86_400)
        func stamp(_ date: Date) -> String { JiraClient.timestamp.string(from: date) }

        let mock = MockJira { sent in
            switch sent.path {
            case "/rest/api/3/myself":
                return MockReply(json: #"{"accountId":"me","displayName":"Me"}"#)
            case "/rest/api/3/search/jql":
                return MockReply(json: #"{"issues":[{"key":"SWEB-1","fields":{"summary":"One"}}],"isLast":true}"#)
            default:
                return MockReply(json: """
                {"total":4,"worklogs":[
                  {"id":"1","author":{"accountId":"me","displayName":"Me"},"timeSpentSeconds":3600,"started":"\(stamp(from.addingTimeInterval(3600)))"},
                  {"id":"2","author":{"accountId":"other","displayName":"Ana"},"timeSpentSeconds":3600,"started":"\(stamp(from.addingTimeInterval(3600)))"},
                  {"id":"3","author":{"accountId":"me","displayName":"Me"},"timeSpentSeconds":600,"started":"\(stamp(from.addingTimeInterval(-7200)))"},
                  {"id":"4","author":{"accountId":"me","displayName":"Me"},"timeSpentSeconds":3600,"started":"\(stamp(from.addingTimeInterval(-1800)))"}
                ]}
                """)
            }
        }

        let found = try await mock.client.myWorklogs(from: from, to: to)

        // 2 is someone else's, 3 ends before the range; 4 runs into it.
        #expect(found.map(\.worklog.id) == ["4", "1"])
        #expect(found.allSatisfy { $0.issue == "SWEB-1" })
        let asked = try #require(mock.requests.first { $0.path.hasSuffix("/worklog") })
        #expect(asked.query["startedBefore"] == JiraClient.milliseconds(to))
        #expect(asked.query["startedAfter"] == JiraClient.milliseconds(from.addingTimeInterval(-86_400)))
    }

    @Test func asksTheGivenIssuesEvenWhenSearchMissesThem() async throws {
        let from = Date(timeIntervalSince1970: 1_799_000_000)
        let started = JiraClient.timestamp.string(from: from.addingTimeInterval(600))
        let mock = MockJira { sent in
            switch sent.path {
            case "/rest/api/3/myself":
                return MockReply(json: #"{"accountId":"me","displayName":"Me"}"#)
            case "/rest/api/3/search/jql":
                return MockReply(json: #"{"issues":[],"isLast":true}"#)
            default:
                return MockReply(json: """
                {"total":1,"worklogs":[{"id":"7","author":{"accountId":"me"},"timeSpentSeconds":600,"started":"\(started)"}]}
                """)
            }
        }

        let found = try await mock.client.myWorklogs(from: from, to: from.addingTimeInterval(86_400), alsoIssues: ["SWEB-5"])

        #expect(found.map(\.issue) == ["SWEB-5"])
        #expect(found.map(\.worklog.id) == ["7"])
    }
}
