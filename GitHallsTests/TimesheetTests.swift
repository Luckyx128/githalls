//
//  TimesheetTests.swift
//  GitHallsTests
//

import Testing
import Foundation
@testable import GitHalls

struct TimesheetTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func parse(_ json: String) throws -> [TimesheetEntry] {
        try Timesheet.parse(Data(json.utf8), timeZone: utc, now: now)
    }

    private func existing(_ start: Date, _ end: Date?) -> ClockifyTimeEntry {
        ClockifyTimeEntry(id: "e", description: "old", projectID: nil, taskID: nil, tagIDs: [], start: start, end: end)
    }

    @Test func readsRowsInTheGivenTimeZone() throws {
        let row = #"[{"date":"2026-11-23","start":"08:00","end":"09:39","issue":"sweb-7719","description":" Kanban "}]"#
        let entry = try #require(try parse(row).first)
        #expect(ClockifyClient.timestamp(entry.start) == "2026-11-23T08:00:00Z")
        #expect(entry.duration == 99 * 60)
        #expect(entry.description == "[SWEB-7719]: Kanban")
    }

    @Test(arguments: [
        #"{"date":"2026-11-23"}"#,
        #"[{"date":"23/11/2026","start":"08:00","end":"09:00","issue":"SWEB-1"}]"#,
        #"[{"date":"2026-11-23","start":"09:00","end":"08:00","issue":"SWEB-1"}]"#,
        #"[{"date":"2030-11-23","start":"08:00","end":"09:00","issue":"SWEB-1"}]"#,
        #"[{"date":"2026-11-23","start":"08:00","end":"09:00","issue":"SWEB"}]"#,
        #"[{"date":"2026-11-23","start":"08:00","end":"09:00"}]"#,
        #"[{"date":"2026-11-23","start":"08:00","end":"09:00","issue":"SWEB-1"},{"date":"2026-11-23","start":"08:30","end":"10:00","issue":"SWEB-2"}]"#
    ])
    func refusesBadFiles(json: String) {
        #expect(throws: TimesheetError.self) { try parse(json) }
    }

    @Test func spotsWhatIsAlreadyInClockify() throws {
        let row = #"[{"date":"2026-11-23","start":"08:00","end":"09:00","issue":"SWEB-1"}]"#
        let entry = try #require(try parse(row).first)
        func verdict(_ others: [ClockifyTimeEntry]) -> TimesheetVerdict {
            Timesheet.verdict(for: entry, existing: others, now: now)
        }

        #expect(verdict([]) == .send)
        #expect(verdict([existing(entry.end, entry.end.addingTimeInterval(60))]) == .send)
        #expect(verdict([existing(entry.start.addingTimeInterval(5), entry.end)]) == .alreadyLogged)
        #expect(verdict([existing(entry.start.addingTimeInterval(1800), entry.end)]) == .overlaps("old"))
        #expect(verdict([existing(entry.start.addingTimeInterval(1800), nil)]) == .overlaps("old"))
    }
}
