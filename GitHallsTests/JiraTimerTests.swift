//
//  JiraTimerTests.swift
//  GitHallsTests
//

import Testing
import Foundation
@testable import GitHalls

@MainActor
struct JiraTimerTests {
    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_799_000_000)
    }

    private func makeTimer(_ mock: MockJira, clock: Clock, defaults: UserDefaults? = nil) -> JiraTimer {
        let timer = JiraTimer(defaults: defaults ?? freshDefaults())
        timer.makeClient = { mock.client }
        timer.now = { clock.now }
        return timer
    }

    private func freshDefaults() -> UserDefaults {
        let name = "JiraTimerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func posted(_ mock: MockJira) -> [SentRequest] {
        mock.requests.filter { $0.method == "POST" && $0.path.hasSuffix("/worklog") }
    }

    @Test func stopLogsTheTimeOnTheIssueToTheMinute() async throws {
        let mock = MockJira { _ in MockReply(json: #"{"id":"1","timeSpentSeconds":5400}"#) }
        let clock = Clock()
        let timer = makeTimer(mock, clock: clock)
        let start = clock.now

        await timer.start(key: "SWEB-1", summary: "Kanban")
        #expect(timer.running?.description == "SWEB-1 · Kanban")
        clock.now = start.addingTimeInterval(90 * 60 + 20)
        #expect(await timer.stop())

        #expect(timer.running == nil)
        let sent = try #require(posted(mock).first)
        #expect(sent.path == "/rest/api/3/issue/SWEB-1/worklog")
        #expect(sent.json?["timeSpentSeconds"] as? Int == 90 * 60)
        #expect(sent.json?["started"] as? String == JiraClient.timestamp.string(from: start))
    }

    @Test func lessThanAMinuteLogsNothing() async {
        let mock = MockJira { _ in MockReply(json: #"{"id":"1","timeSpentSeconds":60}"#) }
        let clock = Clock()
        let timer = makeTimer(mock, clock: clock)

        await timer.start(key: "SWEB-1", summary: "")
        clock.now = clock.now.addingTimeInterval(25)
        #expect(await timer.stop())

        #expect(posted(mock).isEmpty)
        #expect(timer.unsent.isEmpty)
    }

    @Test func startingAnotherIssueLogsTheFirst() async {
        let mock = MockJira { _ in MockReply(json: #"{"id":"1","timeSpentSeconds":600}"#) }
        let clock = Clock()
        let timer = makeTimer(mock, clock: clock)

        await timer.start(key: "SWEB-1", summary: "")
        clock.now = clock.now.addingTimeInterval(600)
        await timer.start(key: "SWEB-1", summary: "")
        #expect(posted(mock).isEmpty, "the same issue keeps running")

        await timer.start(key: "SWEB-2", summary: "")
        #expect(posted(mock).map(\.path) == ["/rest/api/3/issue/SWEB-1/worklog"])
        #expect(timer.running?.issueKey == "SWEB-2")
        #expect(timer.isTiming("SWEB-2"))
    }

    @Test func refusedTimeIsKeptAndSentAgain() async {
        let refuse = Clock()
        refuse.now = .distantFuture
        let mock = MockJira { _ in
            refuse.now == .distantFuture
                ? MockReply(status: 500, json: #"{"errorMessages":["Down"]}"#)
                : MockReply(json: #"{"id":"1","timeSpentSeconds":600}"#)
        }
        let clock = Clock()
        let timer = makeTimer(mock, clock: clock)

        await timer.start(key: "SWEB-1", summary: "")
        clock.now = clock.now.addingTimeInterval(600)
        #expect(await timer.stop() == false)
        #expect(timer.unsent.map(\.seconds) == [600])
        #expect(timer.errorMessage?.contains("SWEB-1") == true)

        refuse.now = .now
        await timer.sendUnsent()
        #expect(timer.unsent.isEmpty)
        #expect(posted(mock).count == 2)
    }

    @Test func aRunningTimerSurvivesARestart() async {
        let mock = MockJira { _ in MockReply(json: "{}") }
        let clock = Clock()
        let defaults = freshDefaults()
        let first = makeTimer(mock, clock: clock, defaults: defaults)
        await first.start(key: "SWEB-9", summary: "Login")

        let second = makeTimer(mock, clock: clock, defaults: defaults)
        #expect(second.running == JiraTimer.Running(issueKey: "SWEB-9", summary: "Login", start: clock.now))
    }

    @Test func roundsToTheNearestMinute() {
        let start = Date(timeIntervalSince1970: 0)
        #expect(JiraTimer.loggedSeconds(from: start, to: start.addingTimeInterval(89)) == 60)
        #expect(JiraTimer.loggedSeconds(from: start, to: start.addingTimeInterval(90)) == 120)
        #expect(JiraTimer.loggedSeconds(from: start, to: start.addingTimeInterval(29)) == 0)
    }

    @Test func eachLoggedStretchIsReportedForClockify() async {
        let refuse = Clock()
        refuse.now = .distantFuture
        let mock = MockJira { _ in
            refuse.now == .distantFuture
                ? MockReply(json: #"{"id":"1","timeSpentSeconds":600}"#)
                : MockReply(status: 500, json: #"{"errorMessages":["Down"]}"#)
        }
        let clock = Clock()
        let timer = makeTimer(mock, clock: clock)
        var reported: [(String, Int)] = []
        timer.onLogged = { running, seconds in reported.append((running.issueKey, seconds)) }

        await timer.start(key: "SWEB-1", summary: "")
        clock.now = clock.now.addingTimeInterval(25)
        await timer.stop()
        #expect(reported.isEmpty, "under a minute nothing is logged anywhere")

        await timer.start(key: "SWEB-1", summary: "")
        clock.now = clock.now.addingTimeInterval(600)
        await timer.start(key: "SWEB-2", summary: "")
        refuse.now = .now
        clock.now = clock.now.addingTimeInterval(1200)
        #expect(await timer.stop() == false)
        #expect(reported.map(\.0) == ["SWEB-1", "SWEB-2"], "a stretch Jira refused still goes to Clockify")
        #expect(reported.map(\.1) == [600, 1200])

        refuse.now = .distantFuture
        await timer.sendUnsent()
        #expect(reported.count == 2, "sending again to Jira does not copy twice")
    }

    @Test func theClockifyCopyKeepsTheStretch() {
        let start = Date(timeIntervalSince1970: 1_799_000_000)
        let draft = ClockifyNewEntry(description: "[SWEB-1]: Kanban", projectID: "p1", taskID: "t1",
                                     tagIDs: ["g"], start: .now)
        let entry = TimeTracker.clockifyEntry(draft, for: JiraTimer.Running(issueKey: "SWEB-1", summary: "Kanban",
                                                                              start: start), seconds: 1800)
        #expect(entry == ClockifyNewEntry(description: "[SWEB-1]: Kanban", projectID: "p1", taskID: "t1",
                                          tagIDs: ["g"], start: start, end: start.addingTimeInterval(1800)))

        let bare = TimeTracker.clockifyEntry(ClockifyNewEntry(description: "[SWEB-1]: ", start: .now),
                                             for: JiraTimer.Running(issueKey: "SWEB-1", summary: "", start: start),
                                             seconds: 60)
        #expect(bare.description == "[SWEB-1]")
    }

    /// Trackers are made with their settings, not switched: switching saves to
    /// the app's real defaults.
    @Test func clockifyGetsACopyOnlyWhileJiraKeepsTheTime() {
        func tracker(usesClockify: Bool, alsoClockify: Bool) -> TimeTracker {
            let clockify = ClockifyViewModel()
            clockify.makeClient = { nil }
            return TimeTracker(clockify: clockify, jira: JiraTimer(defaults: freshDefaults()),
                               usesClockify: usesClockify, alsoClockify: alsoClockify)
        }
        let both = tracker(usesClockify: false, alsoClockify: true)
        #expect(both.copiesToClockify)
        #expect(both.destinationName == "Jira and Clockify")
        #expect(both.jira.onLogged != nil)

        let clockifyOnly = tracker(usesClockify: true, alsoClockify: true)
        #expect(!clockifyOnly.copiesToClockify)
        #expect(clockifyOnly.destinationName == "Clockify")
        #expect(tracker(usesClockify: false, alsoClockify: false).destinationName == "Jira")
    }
}
