//
//  ClockifyViewModel.swift
//  GitHalls
//

import Foundation
import Observation

/// Clockify state, one for the whole app: Clockify runs a single timer per
/// user, so every issue window has to agree on which one is running.
///
/// It does not touch Jira. Time logged here goes to Clockify only, named after
/// the issue; the Jira work log is a separate thing the user fills or not.
@Observable
@MainActor
final class ClockifyViewModel {
    private(set) var user: ClockifyUser?
    private(set) var workspaces: [ClockifyWorkspace] = []
    private(set) var workspaceID: String?
    private(set) var projects: [ClockifyProject] = []
    private(set) var tags: [ClockifyTag] = []

    /// The user's running timer, wherever it was started — the web app, the
    /// browser extension, another window.
    private(set) var running: ClockifyTimeEntry?

    var isLoading = false
    var isWriting = false
    var errorMessage: String?

    /// Writes waiting for Clockify, and the ones it refused, oldest first.
    private(set) var pending: [ClockifyPendingWrite] = []

    /// The last write was kept for later instead of sent: the views say so.
    private(set) var lastWriteQueued = false

    /// Requests left in the hour; nil before the first look.
    private(set) var requestsLeft: Int?

    /// Where the client comes from; tests hand in one wired to a mock session.
    /// Every real one counts against the shared hourly budget.
    var makeClient: () -> ClockifyClient? = {
        ClockifyCredentialsStore.apiKey.map { ClockifyClient(apiKey: $0, budget: .shared) }
    }

    /// Writes that wait for the limit; tests hand in one in a temporary folder.
    var outbox = ClockifyOutbox.shared

    /// The catalog on disk, per key; tests hand in one in a temporary folder.
    var makeCatalog: (String) -> ClockifyCatalogCache = { ClockifyCatalogCache.forKey($0) }

    /// How often a timer started elsewhere is looked for. Clockify's free
    /// plan allows 30 requests an hour, shared with the timer writes.
    static let runningPollInterval: TimeInterval = 15 * 60

    /// The least time between two looks at the running timer that the user
    /// did not ask for: activating the app, opening the menu, an issue.
    static let runningMinimumAge: TimeInterval = 5 * 60

    /// How long today's total is reused before Clockify is asked again.
    static let loggedTodayMaximumAge: TimeInterval = 30 * 60

    private var lastRunningCheck: Date?
    private var loggedTodayCache: (fetchedAt: Date, from: Date, entries: [ClockifyTimeEntry])?

    var isConfigured: Bool { makeClient() != nil }

    /// Forgets everything fetched, so the next `load` starts from the new key.
    func reset() {
        user = nil
        workspaces = []
        workspaceID = nil
        projects = []
        tags = []
        running = nil
        errorMessage = nil
        lastRunningCheck = nil
        loggedTodayCache = nil
    }

    /// Drops the cached catalog, so the next `load` asks Clockify again.
    func forgetCatalog() {
        guard let client = makeClient() else { return }
        makeCatalog(client.apiKey).clear()
    }

    /// Who the key belongs to and what they can log against. Cheap to call
    /// again: it only asks once per key.
    func load() async {
        guard user == nil, !isLoading else { return }
        guard let client = makeClient() else { errorMessage = ClockifyError.notConnected.errorDescription; return }

        isLoading = true
        defer { isLoading = false }

        let catalog = makeCatalog(client.apiKey)
        do {
            let me = try await client.cachedUser(catalog)
            let spaces = try await client.cachedWorkspaces(catalog)
            user = me
            workspaces = spaces

            let remembered = ClockifyPreferences.workspaceID.flatMap { id in spaces.contains { $0.id == id } ? id : nil }
            workspaceID = remembered ?? me.activeWorkspaceID ?? spaces.first?.id
            try await loadWorkspace(client)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        refreshPending()
    }

    func selectWorkspace(_ id: String) async {
        guard id != workspaceID, let client = makeClient() else { return }
        workspaceID = id
        ClockifyPreferences.workspaceID = id
        projects = []
        tags = []

        isLoading = true
        defer { isLoading = false }
        do {
            try await loadWorkspace(client)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadWorkspace(_ client: ClockifyClient) async throws {
        guard let workspaceID else { return }
        let catalog = makeCatalog(client.apiKey)
        projects = try await client.cachedProjects(workspaceID: workspaceID, catalog)
        tags = try await client.cachedTags(workspaceID: workspaceID, catalog)
        // A spent hour must not leave the forms empty: the timer is asked apart.
        await refreshRunning(force: true)
    }

    private var watchTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?

    /// Moves every 30 seconds while a timer runs, for the menu bar's clock.
    /// A `TimelineView` there makes the status item redraw without end.
    private(set) var menuBarNow = Date.now

    /// Keeps `running` current while the app is open, so a timer started in
    /// the browser or the Clockify app shows up within a minute. Calling it
    /// again does nothing.
    /// Every minute it also sends what waits, when the hour allows; Clockify
    /// itself is asked about the timer only every `runningPollInterval`.
    func startWatchingRunning() {
        // A test host must not spend the user's hour.
        guard watchTask == nil, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isConfigured {
                    await self.load()
                    await self.sendPending()
                    let last = self.lastRunningCheck ?? .distantPast
                    if Date.now.timeIntervalSince(last) >= Self.runningPollInterval {
                        await self.refreshRunning(force: true)
                    }
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                if self.running != nil { self.menuBarNow = .now }
            }
        }
    }

    /// Asks again whether a timer runs; another app may have started or stopped
    /// it. Not more often than `runningMinimumAge` unless `force`d, and not at
    /// all while timer writes wait: Clockify's answer would be out of date.
    func refreshRunning(force: Bool = false) async {
        guard let client = makeClient(), let workspaceID, let user else { return }
        refreshPending()
        if let local = Self.runningFromQueue(pending, current: running) {
            running = local
            return
        }
        if !force, let last = lastRunningCheck, Date.now.timeIntervalSince(last) < Self.runningMinimumAge { return }

        lastRunningCheck = .now
        // A failed ask keeps what is on screen; only an answer changes it.
        do {
            running = try await client.with(.background).runningEntry(workspaceID: workspaceID, userID: user.id)
        } catch {}
        refreshPending()
    }

    /// Time in entries finished today, the part before midnight left out,
    /// counting entries still waiting to be sent. Clockify is asked at most
    /// every `loggedTodayMaximumAge`, and again after a write. Nil when it
    /// never answered.
    func loggedToday(now: Date = .now, calendar: Calendar = .current) async -> TimeInterval? {
        guard let client = makeClient(), let workspaceID, let user else { return nil }
        let startOfDay = calendar.startOfDay(for: now)
        // A day earlier too: an entry that runs past midnight starts there.
        let from = startOfDay.addingTimeInterval(-86_400)

        let cache = loggedTodayCache
        if cache == nil || cache?.from != from || now.timeIntervalSince(cache!.fetchedAt) >= Self.loggedTodayMaximumAge {
            if let entries = try? await client.with(.background).entries(
                workspaceID: workspaceID, userID: user.id, from: from, to: now
            ) {
                loggedTodayCache = (now, from, entries)
            }
        }
        guard let fresh = loggedTodayCache, fresh.from == from else { return nil }
        return Self.finishedTime(in: fresh.entries + outbox.pendingEntries(workspaceID: workspaceID), since: startOfDay)
    }

    /// The finished part of `entries` after `start`; a running timer adds nothing.
    nonisolated static func finishedTime(in entries: [ClockifyTimeEntry], since start: Date) -> TimeInterval {
        entries.reduce(0) { total, entry in
            guard let end = entry.end, end > start else { return total }
            return total + end.timeIntervalSince(max(entry.start, start))
        }
    }

    func projectName(id: String?) -> String? {
        id.flatMap { id in projects.first { $0.id == id }?.name }
    }

    func tasks(projectID: String, matching name: String? = nil) async throws -> [ClockifyTask] {
        guard let client = makeClient(), let workspaceID else { throw ClockifyError.notConnected }
        return try await client.cachedTasks(workspaceID: workspaceID, projectID: projectID, name: name,
                                            makeCatalog(client.apiKey))
    }

    // MARK: - Writes

    //
    // Each one is true when the time is safe: sent, or kept to send when the
    // hour allows (`lastWriteQueued` tells which). False only when Clockify
    // refused the entry itself.

    /// Logs a finished stretch of time.
    func addTime(_ entry: ClockifyNewEntry) async -> Bool {
        await write { client, workspaceID, user in
            let result = try await self.outbox.submit([.add(entry)], workspaceID: workspaceID, userID: user.id, client: client)
            return !result.queued.isEmpty
        }
    }

    /// Starts a timer for this entry, stopping whatever runs first: Clockify
    /// keeps one timer per user, and stopping it ourselves keeps its end honest.
    func startTimer(_ entry: ClockifyNewEntry) async -> Bool {
        await write { client, workspaceID, user in
            let now = Date.now
            var timer = entry
            timer.start = now
            timer.end = nil

            var actions: [ClockifyPendingWrite.Action] = []
            if let running = self.running, !self.finishQueuedTimer(running, at: now) {
                actions.append(.stop(end: now))
            }
            actions.append(.add(timer))

            let result = try await self.outbox.submit(actions, workspaceID: workspaceID, userID: user.id, client: client)
            self.running = nil
            if let started = result.created.last(where: \.isRunning) {
                self.running = started
            } else if let queued = result.queued.last {
                self.running = Self.queuedTimer(timer, id: queued.id)
            }
            return !result.queued.isEmpty
        }
    }

    func stopTimer() async -> Bool {
        await write { client, workspaceID, user in
            let now = Date.now
            if let running = self.running, self.finishQueuedTimer(running, at: now) {
                self.running = nil
                return true
            }
            let result = try await self.outbox.submit([.stop(end: now)], workspaceID: workspaceID, userID: user.id, client: client)
            self.running = nil
            return !result.queued.isEmpty
        }
    }

    /// `body` answers whether its write was queued rather than sent.
    private func write(_ body: (ClockifyClient, String, ClockifyUser) async throws -> Bool) async -> Bool {
        guard !isWriting else { return false }
        guard let client = makeClient(), let workspaceID, let user else {
            errorMessage = ClockifyError.notConnected.errorDescription
            return false
        }

        isWriting = true
        defer {
            isWriting = false
            // Today's total moved; the next look asks again.
            loggedTodayCache = nil
            refreshPending()
        }
        do {
            lastWriteQueued = try await body(client, workspaceID, user)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Waiting writes

    /// Sends what waits, as far as the hour allows.
    func sendPending() async {
        refreshPending()
        guard pending.contains(where: { !$0.rejected }), let client = makeClient() else { return }
        let report = await outbox.flush(client: client)
        if report.sent > 0 { loggedTodayCache = nil }
        refreshPending()
    }

    /// What to tell the user after a write: `sent`, or that it waits.
    func outcome(_ sent: String) -> String {
        lastWriteQueued ? "Saved here; it goes to Clockify when the hourly limit allows." : sent
    }

    /// A refused write the user wants tried again.
    func retryPending(_ write: ClockifyPendingWrite) async {
        outbox.retry(id: write.id)
        await sendPending()
    }

    /// Lets a waiting or refused write go; its time is not logged.
    func discardPending(_ write: ClockifyPendingWrite) {
        outbox.remove(id: write.id)
        refreshPending()
        if let running, running.id == Self.queuedTimerPrefix + write.id.uuidString { self.running = nil }
    }

    func refreshPending() {
        pending = outbox.all
        requestsLeft = makeClient()?.budget?.remaining
    }

    /// The id a timer gets while its start waits in the queue.
    static let queuedTimerPrefix = "queued:"

    nonisolated static func queuedTimer(_ entry: ClockifyNewEntry, id: UUID) -> ClockifyTimeEntry {
        ClockifyTimeEntry(id: queuedTimerPrefix + id.uuidString, description: entry.description,
                          projectID: entry.projectID, taskID: entry.taskID, tagIDs: entry.tagIDs,
                          start: entry.start, end: nil)
    }

    /// A timer whose start still waits is ended in the queue: one finished
    /// entry goes instead of a start and a stop.
    private func finishQueuedTimer(_ timer: ClockifyTimeEntry, at end: Date) -> Bool {
        guard timer.id.hasPrefix(Self.queuedTimerPrefix),
              let id = UUID(uuidString: String(timer.id.dropFirst(Self.queuedTimerPrefix.count)))
        else { return false }
        return outbox.finishQueuedTimer(id: id, end: end)
    }

    /// What runs once the waiting timer writes go; nil when none wait, and
    /// Clockify's own answer is the one to trust.
    nonisolated static func runningFromQueue(_ writes: [ClockifyPendingWrite],
                                             current: ClockifyTimeEntry?) -> ClockifyTimeEntry?? {
        var touched = false
        var running = current
        for write in writes where !write.rejected {
            switch write.action {
            case .add(let entry) where entry.end == nil:
                running = queuedTimer(entry, id: write.id)
                touched = true
            case .stop:
                running = nil
                touched = true
            case .add:
                continue
            }
        }
        return touched ? .some(running) : nil
    }

    /// What a timer for this issue starts with when nobody fills the form:
    /// "[KEY]: summary", the project and tags this Jira project used last, and
    /// the task named after the key.
    func draft(key: String, summary: String) async -> ClockifyNewEntry {
        var entry = ClockifyNewEntry(description: Self.description(key: key, summary: summary), start: .now)
        guard let workspaceID else { return entry }

        let project = JiraIssueKey.project(of: key)
        if let projectID = ClockifyPreferences.projectID(forJiraProject: project, workspaceID: workspaceID),
           projects.contains(where: { $0.id == projectID }) {
            entry.projectID = projectID
            let found = (try? await tasks(projectID: projectID, matching: key)) ?? []
            entry.taskID = Self.task(for: key, in: found)?.id
        }
        let known = Set(tags.map(\.id))
        entry.tagIDs = ClockifyPreferences.tagIDs(forJiraProject: project, workspaceID: workspaceID).filter(known.contains)
        return entry
    }

    // MARK: - Helpers for an issue

    /// "[SWEB-6851]: (Front) Melhoria pdf", the way the Clockify extension names it.
    nonisolated static func description(key: String, summary: String) -> String {
        "[\(key)]: \(summary)"
    }

    /// The task the Jira integration made for this issue: its name is the key,
    /// or starts with it.
    nonisolated static func task(for key: String, in tasks: [ClockifyTask]) -> ClockifyTask? {
        let upper = key.uppercased()
        return tasks.first { $0.name.uppercased() == upper }
            ?? tasks.first { $0.name.uppercased().hasPrefix(upper) }
    }

    /// "SWEB" from "SWEB-6851".
    nonisolated static func jiraProjectKey(of issueKey: String) -> String {
        String(issueKey.split(separator: "-").first ?? Substring(issueKey))
    }

    /// "1:05", short enough for the menu bar.
    nonisolated static func shortClock(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int(interval)) / 60
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// "01:05:09", the way a timer reads.
    nonisolated static func clock(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}
