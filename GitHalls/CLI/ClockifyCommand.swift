//
//  ClockifyCommand.swift
//  GitHalls
//

import Foundation

/// `githalls clockify …`: the app's own Clockify connection from a terminal.
/// It reads the key the app keeps in the Keychain and never prints it.
struct ClockifyCommand {
    static let usage = """
    Usage: githalls clockify <command>

      status                          account, workspace and running timer
      projects | tags                 what entries can be logged against
      entries <from> [to]             logged time, days as yyyy-MM-dd
      import <file.json> [--send]     log a timesheet; without --send only shows it
      start <KEY> [description]       time an issue; no-op when it is already timed
      stop                            stop the running timer

    import and start take --project <name or id> and --tag <name or id> (repeatable).
    Without them, the ones last used for the Jira project are kept, if any.
    """

    private struct Options {
        var words: [String] = []
        var send = false
        var project: String?
        var tags: [String] = []
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private struct Session {
        let client: ClockifyClient
        let user: ClockifyUser
        let workspace: ClockifyWorkspace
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
            case "projects": return try await projects()
            case "tags": return try await tags()
            case "entries": return try await entries(options)
            case "import": return try await importTimesheet(options)
            case "start": return try await start(options)
            case "stop": return try await stop()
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
        let session = try await connect()
        describe(session)
        if let running = try await running(session) {
            print("Running: \(running.description) (\(ClockifyViewModel.shortClock(Date.now.timeIntervalSince(running.start))))")
        } else {
            print("Running: nothing")
        }
        return 0
    }

    private static func projects() async throws -> Int32 {
        let session = try await connect()
        for project in try await session.client.projects(workspaceID: session.workspace.id) {
            print("\(project.id)\t\(project.label)")
        }
        return 0
    }

    private static func tags() async throws -> Int32 {
        let session = try await connect()
        for tag in try await session.client.tags(workspaceID: session.workspace.id) { print("\(tag.id)\t\(tag.name)") }
        return 0
    }

    private static func entries(_ options: Options) async throws -> Int32 {
        guard let first = options.words.first, let from = Timesheet.day(first),
              let to = Timesheet.day(options.words.dropFirst().first ?? first)
        else { throw Failure("entries needs a day: yyyy-MM-dd") }

        let session = try await connect()
        let found = try await session.client.entries(
            workspaceID: session.workspace.id, userID: session.user.id, from: from, to: nextDay(to)
        )
        for entry in found.sorted(by: { $0.start < $1.start }) {
            let end = entry.end.map(time) ?? "…"
            print("\(day(entry.start))  \(time(entry.start))–\(end)  \(entry.description)")
        }
        print("\(found.count) entries")
        return 0
    }

    private static func importTimesheet(_ options: Options) async throws -> Int32 {
        guard let path = options.words.first else { throw Failure("import needs a file.") }
        let entries = try Timesheet.parse(Data(contentsOf: URL(fileURLWithPath: path)))
        guard let from = entries.map(\.start).min(), let to = entries.map(\.end).max() else {
            throw Failure("The timesheet is empty.")
        }

        let session = try await connect()
        describe(session)
        // A day earlier too: an entry that runs past midnight starts there.
        let existing = try await session.client.entries(
            workspaceID: session.workspace.id, userID: session.user.id,
            from: from.addingTimeInterval(-86_400), to: to
        )

        // Every name is resolved before anything is sent.
        let plan = try await plan(entries, options, session)
        var pending: [(TimesheetEntry, ClockifyNewEntry)] = []
        var left = 0
        for (entry, draft) in plan {
            let mark: String
            switch Timesheet.verdict(for: entry, existing: existing) {
            case .send:
                mark = "new     "
                pending.append((entry, draft))
            case .alreadyLogged:
                mark = "logged  "
            case .overlaps(let other):
                mark = "OVERLAPS \"\(other)\" "
                left += 1
            }
            print("\(mark) \(line(entry))")
        }
        let total = pending.reduce(0) { $0 + $1.0.duration }
        print("\(pending.count) to send, \(ClockifyViewModel.shortClock(total)) in all; \(left) overlapping left out")

        guard options.send else {
            print("Nothing was sent. Run again with --send to log these.")
            return left == 0 ? 0 : 1
        }
        for (index, (entry, draft)) in pending.enumerated() {
            do {
                _ = try await session.client.addEntry(workspaceID: session.workspace.id, draft)
            } catch {
                throw Failure("""
                Stopped at: \(line(entry))
                \(error.localizedDescription)
                \(index) of \(pending.count) were sent; running it again skips those.
                """)
            }
        }
        remember(options, plan.map(\.1), entries, session)
        print("Sent \(pending.count).")
        return left == 0 ? 0 : 1
    }

    private static func start(_ options: Options) async throws -> Int32 {
        guard let word = options.words.first, let key = JiraIssueKey.find(in: word) else {
            throw Failure("start needs an issue key, such as SWEB-1.")
        }
        let session = try await connect()
        let running = try await running(session)
        if let running, JiraIssueKey.mentions(key, in: running.description) {
            print("Already timing \(running.description)")
            return 0
        }

        let typed = options.words.dropFirst().joined(separator: " ")
        let note = typed.isEmpty ? await summary(of: key) : typed
        let entry = TimesheetEntry(issue: key, note: note, start: .now, end: .now)
        guard var draft = try await plan([entry], options, session).first?.1 else { return 1 }
        draft.end = nil

        if running != nil {
            _ = try await session.client.stopTimer(workspaceID: session.workspace.id, userID: session.user.id)
        }
        _ = try await session.client.addEntry(workspaceID: session.workspace.id, draft)
        remember(options, [draft], [entry], session)
        print("Timing \(draft.description)")
        return 0
    }

    private static func stop() async throws -> Int32 {
        let session = try await connect()
        guard let running = try await running(session) else {
            print("No timer is running.")
            return 0
        }
        _ = try await session.client.stopTimer(workspaceID: session.workspace.id, userID: session.user.id)
        print("Stopped \(running.description)")
        return 0
    }

    // MARK: - Pieces

    private static func connect() async throws -> Session {
        guard let key = ClockifyCredentialsStore.apiKey else { throw ClockifyError.notConnected }
        let client = ClockifyClient(apiKey: key)
        let user = try await client.user()
        let spaces = try await client.workspaces()
        let wanted = [ClockifyPreferences.workspaceID, user.activeWorkspaceID].compactMap { $0 }
        guard let workspace = wanted.lazy.compactMap({ id in spaces.first { $0.id == id } }).first ?? spaces.first else {
            throw Failure("This account has no workspace.")
        }
        return Session(client: client, user: user, workspace: workspace)
    }

    private static func running(_ session: Session) async throws -> ClockifyTimeEntry? {
        try await session.client.runningEntry(workspaceID: session.workspace.id, userID: session.user.id)
    }

    /// Entries with project, tags and task filled in. All three are optional:
    /// a personal workspace may have none of them.
    private static func plan(
        _ entries: [TimesheetEntry], _ options: Options, _ session: Session
    ) async throws -> [(TimesheetEntry, ClockifyNewEntry)] {
        let workspaceID = session.workspace.id
        let projects = try await session.client.projects(workspaceID: workspaceID)
        let tags = try await session.client.tags(workspaceID: workspaceID)
        let project = try options.project.map { name in
            try pick(name, from: projects, kind: "project", id: \.id, name: \.name)
        }
        let chosenTags = try options.tags.map { try pick($0, from: tags, kind: "tag", id: \.id, name: \.name).id }

        var taskByIssue: [String: String?] = [:]
        var result: [(TimesheetEntry, ClockifyNewEntry)] = []
        for entry in entries {
            var draft = ClockifyNewEntry(description: entry.description, start: entry.start, end: entry.end)
            draft.projectID = project?.id
            draft.tagIDs = chosenTags
            if let issue = entry.issue {
                let jira = JiraIssueKey.project(of: issue)
                if draft.projectID == nil,
                   let known = ClockifyPreferences.projectID(forJiraProject: jira, workspaceID: workspaceID),
                   projects.contains(where: { $0.id == known }) {
                    draft.projectID = known
                }
                if draft.tagIDs.isEmpty {
                    let known = Set(tags.map(\.id))
                    draft.tagIDs = ClockifyPreferences.tagIDs(forJiraProject: jira, workspaceID: workspaceID)
                        .filter(known.contains)
                }
                if let projectID = draft.projectID {
                    if taskByIssue[issue] == nil {
                        let found = try await session.client.tasks(workspaceID: workspaceID, projectID: projectID, name: issue)
                        taskByIssue[issue] = .some(ClockifyViewModel.task(for: issue, in: found)?.id)
                    }
                    draft.taskID = taskByIssue[issue] ?? nil
                }
            }
            result.append((entry, draft))
        }
        return result
    }

    /// Keeps a project or tags named on the command line as this Jira project's default.
    private static func remember(_ options: Options, _ drafts: [ClockifyNewEntry], _ entries: [TimesheetEntry], _ session: Session) {
        guard options.project != nil || !options.tags.isEmpty else { return }
        for (draft, entry) in zip(drafts, entries) {
            guard let issue = entry.issue else { continue }
            ClockifyPreferences.remember(
                projectID: draft.projectID, tagIDs: draft.tagIDs,
                forJiraProject: JiraIssueKey.project(of: issue), workspaceID: session.workspace.id
            )
        }
    }

    private static func pick<Item>(
        _ wanted: String, from items: [Item], kind: String, id: (Item) -> String, name: (Item) -> String
    ) throws -> Item {
        if let exact = items.first(where: { id($0) == wanted }) { return exact }
        let named = items.filter { name($0).localizedCaseInsensitiveCompare(wanted) == .orderedSame }
        guard let only = named.first, named.count == 1 else {
            throw Failure(named.isEmpty ? "No \(kind) called \"\(wanted)\"." : "Several called \"\(wanted)\"; use the id.")
        }
        return only
    }

    /// The issue's Jira summary; nil when Jira is not connected or does not know it.
    private static func summary(of key: String) async -> String? {
        guard let credentials = JiraCredentialsStore.current else { return nil }
        return try? await JiraClient(credentials: credentials).issue(key: key).summary
    }

    private static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var rest = arguments[...]
        while let word = rest.popFirst() {
            switch word {
            case "--send":
                options.send = true
            case "--project", "--tag":
                guard let value = rest.popFirst() else { throw Failure("\(word) needs a value.") }
                if word == "--project" { options.project = value } else { options.tags.append(value) }
            case _ where word.hasPrefix("--"):
                throw Failure("Unknown option: \(word)")
            default:
                options.words.append(word)
            }
        }
        return options
    }

    // MARK: - Printing

    private static func describe(_ session: Session) {
        print("Account: \(session.user.name) · workspace: \(session.workspace.name)")
    }

    private static func line(_ entry: TimesheetEntry) -> String {
        "\(day(entry.start))  \(time(entry.start))–\(time(entry.end))  \(entry.description)"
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
