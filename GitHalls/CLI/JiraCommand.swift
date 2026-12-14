//
//  JiraCommand.swift
//  GitHalls
//

import Foundation

/// `githalls jira …`: time logged on Jira issues (the issue's Time tracking),
/// from a terminal. It uses the site and token the app keeps and never prints
/// the token.
struct JiraCommand {
    static let usage = """
    Usage: githalls jira <command>

      status                          site and account
      worklogs <from> [to]            your logged time, days as yyyy-MM-dd
      import <file.json> [--send]     log a timesheet; without --send only shows it
      delete <KEY> <worklog id>       delete one of your worklogs (ids are in `worklogs`)

    The timesheet is the one `githalls clockify import` reads:
      [{"date":"2026-11-23","start":"08:00","end":"09:39","issue":"SWEB-7719","description":"..."}]
    Every entry needs an issue: Jira logs time on an issue. One without is left out.
    The description becomes the worklog's comment.
    """

    private struct Options {
        var words: [String] = []
        var send = false
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// The process exit code: 0 done, 1 failed or left entries out, 2 misused.
    static func run(_ arguments: [String]) async -> Int32 {
        guard let command = arguments.first, command != "help", command != "--help" else {
            print(usage)
            return arguments.isEmpty ? 2 : 0
        }
        do {
            let options = try parse(Array(arguments.dropFirst()))
            switch command {
            case "status": return try await status()
            case "worklogs": return try await worklogs(options)
            case "import": return try await importTimesheet(options)
            case "delete": return try await delete(options)
            default:
                fail("Unknown command: \(command)\n\n\(usage)")
                return 2
            }
        } catch {
            fail(error.localizedDescription)
            return 1
        }
    }

    // MARK: - Commands

    private static func status() async throws -> Int32 {
        let client = try connect()
        let me = try await client.myself()
        print("Site: \(client.credentials.site.absoluteString) · account: \(me.displayName)")
        return 0
    }

    private static func worklogs(_ options: Options) async throws -> Int32 {
        guard let first = options.words.first, let from = Timesheet.day(first),
              let to = Timesheet.day(options.words.dropFirst().first ?? first)
        else { throw Failure("worklogs needs a day: yyyy-MM-dd") }

        let found = try await connect().myWorklogs(from: from, to: nextDay(to))
        var total = 0
        for (issue, log) in found {
            guard let started = log.started, let end = log.end else { continue }
            print("\(day(started))  \(time(started))–\(time(end))  \(issue)  #\(log.id)  \(log.comment)")
            total += log.timeSpentSeconds
        }
        print("\(found.count) worklogs, \(JiraWorklog.format(seconds: total)) in all")
        return 0
    }

    private static func importTimesheet(_ options: Options) async throws -> Int32 {
        guard let path = options.words.first else { throw Failure("import needs a file.") }
        let entries = try Timesheet.parse(Data(contentsOf: URL(fileURLWithPath: path)))
        guard let from = entries.map(\.start).min(), let to = entries.map(\.end).max() else {
            throw Failure("The timesheet is empty.")
        }

        let client = try connect()
        let me = try await client.myself()
        print("Site: \(client.credentials.site.host() ?? client.credentials.site.absoluteString) · account: \(me.displayName)")

        // Every issue of the account, not just the file's: an hour logged on
        // another issue would be counted twice just the same.
        let issues = Array(Set(entries.compactMap(\.issue))).sorted()
        let existing = try await client.myWorklogs(from: from, to: to, alsoIssues: issues).compactMap { issue, log in
            log.started.map { TimesheetSpan(start: $0, end: log.end, label: log.comment.isEmpty ? issue : "\(issue) \(log.comment)") }
        }

        var pending: [(entry: TimesheetEntry, issue: String)] = []
        var left = 0
        for entry in entries {
            let mark: String
            if let issue = entry.issue {
                switch Timesheet.verdict(for: entry, worklogs: existing) {
                case .send:
                    mark = "new     "
                    pending.append((entry, issue))
                case .alreadyLogged:
                    mark = "logged  "
                case .overlaps(let other):
                    mark = "OVERLAPS \"\(other)\" "
                    left += 1
                }
            } else {
                mark = "NO ISSUE"
                left += 1
            }
            print("\(mark) \(line(entry))")
        }
        let total = pending.reduce(0) { $0 + Int($1.entry.duration) }
        print("\(pending.count) to send, \(JiraWorklog.format(seconds: total)) in all; \(left) left out")

        guard options.send else {
            print("Nothing was sent. Run again with --send to log these.")
            return left == 0 ? 0 : 1
        }
        for (index, (entry, issue)) in pending.enumerated() {
            do {
                _ = try await client.addWorklog(key: issue, seconds: Int(entry.duration), started: entry.start,
                                                comment: entry.note)
            } catch {
                throw Failure("""
                Stopped at: \(line(entry))
                \(error.localizedDescription)
                \(index) of \(pending.count) were sent; running it again skips those.
                """)
            }
        }
        print("Sent \(pending.count).")
        return left == 0 ? 0 : 1
    }

    /// Only the account's own worklog: Jira would let an admin delete anyone's.
    private static func delete(_ options: Options) async throws -> Int32 {
        guard options.words.count == 2, let key = JiraIssueKey.find(in: options.words[0]) else {
            throw Failure("delete needs an issue key and a worklog id, such as: delete SWEB-1 10234")
        }
        let id = options.words[1].trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let client = try connect()
        let me = try await client.myself().accountID
        guard let log = try await client.worklogs(key: key).first(where: { $0.id == id }) else {
            throw Failure("\(key) has no worklog \(id).")
        }
        guard log.author?.accountID == me else { throw Failure("Worklog \(id) on \(key) is not yours.") }
        try await client.deleteWorklog(key: key, id: id)
        let when = log.started.map { "\(day($0)) \(time($0)) " } ?? ""
        print("Deleted \(when)\(log.timeSpent) on \(key).")
        return 0
    }

    // MARK: - Pieces

    private static func connect() throws -> JiraClient {
        guard let credentials = JiraCredentialsStore.current else { throw JiraCredentialsError.missing }
        return JiraClient(credentials: credentials)
    }

    private static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        for word in arguments {
            switch word {
            case "--send": options.send = true
            case _ where word.hasPrefix("--"): throw Failure("Unknown option: \(word)")
            default: options.words.append(word)
            }
        }
        return options
    }

    private static func line(_ entry: TimesheetEntry) -> String {
        "\(day(entry.start))  \(time(entry.start))–\(time(entry.end))  \(entry.issue ?? "—")  \(entry.note ?? "")"
    }

    private static func fail(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    private static func nextDay(_ date: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86_400)
    }

    private static func day(_ date: Date) -> String { format(date, "yyyy-MM-dd") }
    private static func time(_ date: Date) -> String { format(date, "HH:mm") }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
