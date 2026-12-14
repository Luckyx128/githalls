//
//  Timesheet.swift
//  GitHalls
//

import Foundation

/// One stretch of finished work, read from a timesheet file and not sent yet.
nonisolated struct TimesheetEntry: Equatable {
    let issue: String?
    let note: String?
    let start: Date
    let end: Date

    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// "[SWEB-1]: note", or whichever half there is.
    var description: String {
        switch (issue, note) {
        case let (issue?, note?): "[\(issue)]: \(note)"
        case let (issue?, nil): "[\(issue)]"
        case let (nil, note?): note
        case (nil, nil): ""
        }
    }
}

nonisolated enum TimesheetError: LocalizedError, Equatable {
    case notAList
    case row(Int, String)

    var errorDescription: String? {
        switch self {
        case .notAList:
            "The timesheet must be a JSON list of {date, start, end, issue, description}."
        case .row(let number, let problem):
            "Entry \(number): \(problem)"
        }
    }
}

/// Time already logged somewhere, for telling a new entry apart from a repeat.
nonisolated struct TimesheetSpan: Equatable {
    let start: Date
    let end: Date?
    let label: String
}

/// What to do with an entry, given what Clockify or Jira already has.
nonisolated enum TimesheetVerdict: Equatable {
    case send
    /// The very same stretch is there: an earlier import, or logged by hand.
    case alreadyLogged
    /// Something else covers part of it; sending would count the time twice.
    case overlaps(String)
}

nonisolated enum Timesheet {
    private struct Row: Decodable {
        let date: String
        let start: String
        let end: String
        let issue: String?
        let description: String?
    }

    /// Reads and checks a whole file; one bad row refuses all of it.
    static func parse(_ data: Data, timeZone: TimeZone = .current, now: Date = .now) throws -> [TimesheetEntry] {
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { throw TimesheetError.notAList }

        var entries: [TimesheetEntry] = []
        for (index, row) in rows.enumerated() {
            let number = index + 1
            guard let start = moment(row.date, row.start, timeZone), let end = moment(row.date, row.end, timeZone) else {
                throw TimesheetError.row(number, "dates are yyyy-MM-dd and times HH:mm.")
            }
            guard end > start else { throw TimesheetError.row(number, "it ends before it starts.") }
            guard end <= now else { throw TimesheetError.row(number, "it ends in the future.") }

            let issue = clean(row.issue)
            if let issue, JiraIssueKey.find(in: issue) != issue.uppercased() {
                throw TimesheetError.row(number, "\"\(issue)\" is not an issue key.")
            }
            let entry = TimesheetEntry(issue: issue?.uppercased(), note: clean(row.description), start: start, end: end)
            guard !entry.description.isEmpty else { throw TimesheetError.row(number, "it needs an issue or a description.") }
            if let other = entries.firstIndex(where: { $0.start < end && $0.end > start }) {
                throw TimesheetError.row(number, "it overlaps entry \(other + 1).")
            }
            entries.append(entry)
        }
        return entries
    }

    static func verdict(for entry: TimesheetEntry, existing: [ClockifyTimeEntry], now: Date = .now) -> TimesheetVerdict {
        verdict(for: entry, spans: existing.map { TimesheetSpan(start: $0.start, end: $0.end, label: $0.description) }, now: now)
    }

    /// The same check against Jira: a worklog has a start and a length.
    static func verdict(for entry: TimesheetEntry, worklogs: [TimesheetSpan]) -> TimesheetVerdict {
        verdict(for: entry, spans: worklogs, now: .distantFuture)
    }

    /// `end` nil is a timer still running, which reaches `now`.
    static func verdict(for entry: TimesheetEntry, spans: [TimesheetSpan], now: Date) -> TimesheetVerdict {
        let touching = spans.filter { $0.start < entry.end && ($0.end ?? now) > entry.start }
        guard let first = touching.first else { return .send }
        // Both keep seconds; a hand-made entry may be a few off.
        let same = touching.contains { other in
            abs(other.start.timeIntervalSince(entry.start)) < 60
                && other.end.map { abs($0.timeIntervalSince(entry.end)) < 60 } == true
        }
        return same ? .alreadyLogged : .overlaps(first.label)
    }

    /// Both bounds of a day, for asking Clockify what it has.
    static func day(_ text: String, timeZone: TimeZone = .current) -> Date? {
        moment(text, "00:00", timeZone)
    }

    private static func moment(_ date: String, _ time: String, _ timeZone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.isLenient = false
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: "\(date) \(time)")
    }

    private static func clean(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
}
