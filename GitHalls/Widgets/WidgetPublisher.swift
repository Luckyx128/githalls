//
//  WidgetPublisher.swift
//  GitHalls
//

import AppKit
import Foundation
import Observation
import WidgetKit

/// Keeps the desktop widgets current. The widgets run sandboxed and cannot
/// run git or reach the Keychain, so the app writes what they show into the
/// App Group container and asks WidgetKit to redraw, only when it changed.
///
/// It also answers the widgets: a tap opens a `githalls://` link, the Stop
/// button posts a notification.
@MainActor
final class WidgetPublisher {
    /// The one the app made, for the URL handler and the notification callback.
    private(set) static weak var shared: WidgetPublisher?

    /// How many repositories the snapshot carries; the large widget shows six.
    static let repositoryLimit = 8

    private let repository: RepositoryViewModel
    private let tracker: TimeTracker
    private let jira: JiraViewModel
    private let pullRequests: PullRequestsViewModel
    private let git = GitService()

    private var started = false
    private var lastClockify: ClockifyWidgetSnapshot?
    private var lastRepositories: RepositoriesWidgetSnapshot?
    private var loggedToday: (day: Date, time: TimeInterval)?
    private var repositoriesTask: Task<Void, Never>?
    private var lastPullRequests: PullRequestsWidgetSnapshot?
    private var pullRequestsAskedAt: Date?
    private var lastJira: JiraWidgetSnapshot?
    private var jiraTask: Task<Void, Never>?
    /// The sprint changes every two weeks; asking once in a while is enough.
    private var jiraSprint: (issueKey: String, sprint: JiraSprint?, askedAt: Date)?

    init(repository: RepositoryViewModel, tracker: TimeTracker, jira: JiraViewModel,
         pullRequests: PullRequestsViewModel) {
        self.repository = repository
        self.tracker = tracker
        self.jira = jira
        self.pullRequests = pullRequests
        Self.shared = self
    }

    func start() {
        // A test run hosts the app: no git sweeps, no snapshots written.
        guard !started, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        started = true
        observeStopRequests()

        track { [tracker] in
            _ = tracker.usesClockify
            _ = tracker.running
            _ = tracker.clockify.user
            _ = tracker.clockify.projects
        } onChange: { [weak self] in
            self?.clockifyChanged()
        }
        track { [repository] in
            _ = repository.repositoryURL
            _ = repository.changes
            _ = repository.currentBranch
            _ = repository.syncAhead
            _ = repository.syncBehind
            _ = repository.savedRepositoryURLs
        } onChange: { [weak self] in
            self?.scheduleRepositories()
        }

        // The repositories not open in the window change too: a commit from
        // the terminal, a fetch elsewhere.
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshRepositories()
                try? await Task.sleep(for: .seconds(120))
            }
        }
        // A card moved on the board, or the board was reloaded.
        track { [jira] in
            _ = jira.groups
        } onChange: { [weak self] in
            self?.scheduleJira()
        }

        // The section's own refresh answers the widget too.
        track { [pullRequests] in
            _ = pullRequests.snapshot
        } onChange: { [weak self] in
            self?.publishPullRequests()
        }

        // Reviews, checks and merges happen on GitHub, not here.
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshPullRequests()
                try? await Task.sleep(for: .seconds(180))
            }
        }
        // Coming back to the app is when someone just pushed or opened one.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let asked = self.pullRequestsAskedAt, Date.now.timeIntervalSince(asked) > 60 else { return }
                async let pullRequests: Void = self.refreshPullRequests()
                async let jira: Void = self.refreshJira()
                _ = await (pullRequests, jira)
            }
        }
        // Issues move on the web and in other people's hands.
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshJira()
                try? await Task.sleep(for: .seconds(300))
            }
        }
        // Time logged from the web app or the CLI, and the day turning over.
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await self?.refreshLoggedToday()
                self?.publishClockify()
            }
        }
        clockifyChanged()
    }

    // MARK: - Clockify

    private func clockifyChanged() {
        publishClockify()
        // A timer that stopped moved its time into today's total.
        Task {
            await refreshLoggedToday()
            publishClockify()
        }
    }

    private func refreshLoggedToday() async {
        let now = Date.now
        guard let time = await tracker.loggedToday(now: now) else { return }
        loggedToday = (Calendar.current.startOfDay(for: now), time)
    }

    private func publishClockify(force: Bool = false) {
        let clockify = tracker.clockify
        let connected = tracker.isConfigured
        // Not loaded yet: "no timer" now would only be a guess.
        if tracker.usesClockify && connected && clockify.user == nil && !force { return }

        let now = Date.now
        let calendar = Calendar.current
        let running = tracker.running.map {
            ClockifyWidgetSnapshot.Running(
                description: $0.description,
                projectName: tracker.usesClockify ? clockify.projectName(id: clockify.running?.projectID) : nil,
                start: $0.start
            )
        }
        let logged = loggedToday.flatMap { calendar.isDate($0.day, inSameDayAs: now) ? $0.time : nil } ?? 0
        let snapshot = ClockifyWidgetSnapshot(
            isConnected: connected, running: running,
            day: calendar.startOfDay(for: now), loggedToday: logged, updatedAt: now,
            service: tracker.serviceName
        )
        guard force || snapshot.content != lastClockify?.content,
              WidgetSnapshotStore.write(snapshot, to: WidgetSnapshotStore.clockifyFile)
        else { return }
        lastClockify = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.clockify)
    }

    /// The widget's Stop: the app may have just launched for it, so it waits
    /// for Clockify to load and asks again what runs before stopping.
    func stopTimer() async {
        guard tracker.usesClockify else {
            await tracker.stop()
            await refreshLoggedToday()
            publishClockify(force: true)
            return
        }
        let clockify = tracker.clockify
        if clockify.isLoading {
            for _ in 0..<50 where clockify.isLoading {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        await clockify.load()
        await clockify.refreshRunning(force: true)
        if clockify.running != nil {
            _ = await clockify.stopTimer()
        }
        await refreshLoggedToday()
        publishClockify(force: true)
    }

    private func observeStopRequests() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, _, _, _, _ in
                Task { @MainActor in await WidgetPublisher.shared?.stopTimer() }
            },
            WidgetLink.stopTimerNotification as CFString,
            nil,
            .deliverImmediately
        )
    }

    // MARK: - Repositories

    private func scheduleRepositories() {
        repositoriesTask?.cancel()
        repositoriesTask = Task { [weak self] in
            // A refresh sets several properties one after another.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self?.refreshRepositories()
        }
    }

    private func refreshRepositories() async {
        let openPath = repository.repositoryURL?.standardizedFileURL.path
        var paths: [String] = openPath.map { [$0] } ?? []
        for url in repository.savedRepositoryURLs {
            let path = url.standardizedFileURL.path
            if !paths.contains(path) { paths.append(path) }
        }
        let wanted = Array(paths.filter { FileManager.default.fileExists(atPath: $0) }.prefix(Self.repositoryLimit))

        let git = self.git
        let found = await withTaskGroup(of: (Int, RepositoriesWidgetSnapshot.Repository?).self) { group in
            for (index, path) in wanted.enumerated() {
                group.addTask {
                    let url = URL(fileURLWithPath: path)
                    guard let status = await git.branchSummary(at: url) else { return (index, nil) }
                    return (index, RepositoriesWidgetSnapshot.Repository(
                        path: path,
                        name: url.lastPathComponent,
                        branch: status.branch,
                        changedFiles: status.summary.changedFiles,
                        ahead: status.summary.ahead,
                        behind: status.summary.behind,
                        isOpen: path == openPath
                    ))
                }
            }
            var byIndex: [Int: RepositoriesWidgetSnapshot.Repository] = [:]
            for await (index, repository) in group {
                byIndex[index] = repository
            }
            return wanted.indices.compactMap { byIndex[$0] }
        }

        let snapshot = RepositoriesWidgetSnapshot(repositories: found, updatedAt: .now)
        guard snapshot.content != lastRepositories?.content,
              WidgetSnapshotStore.write(snapshot, to: WidgetSnapshotStore.repositoriesFile)
        else { return }
        lastRepositories = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.repositories)
    }

    // MARK: - Pull requests

    private func refreshPullRequests() async {
        pullRequestsAskedAt = .now
        await pullRequests.refresh()
        publishPullRequests()
    }

    private func publishPullRequests() {
        guard let snapshot = pullRequests.snapshot,
              snapshot.content != lastPullRequests?.content,
              WidgetSnapshotStore.write(snapshot, to: WidgetSnapshotStore.pullRequestsFile)
        else { return }
        lastPullRequests = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.pullRequests)
    }

    // MARK: - Jira

    private func scheduleJira() {
        jiraTask?.cancel()
        jiraTask = Task { [weak self] in
            // A move answers in a moment; Jira's search catches up a little later.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.refreshJira()
        }
    }

    private func refreshJira() async {
        let snapshot: JiraWidgetSnapshot
        if let client = jira.clientFactory() {
            do {
                snapshot = try await jiraSnapshot(client: client)
            } catch JiraError.unauthorized {
                snapshot = .disconnected
            } catch {
                // Offline or rate limited: keep what the widget shows.
                return
            }
        } else {
            snapshot = .disconnected
        }
        guard snapshot.content != lastJira?.content,
              WidgetSnapshotStore.write(snapshot, to: WidgetSnapshotStore.jiraFile)
        else { return }
        lastJira = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.jira)
    }

    private func jiraSnapshot(client: JiraClient) async throws -> JiraWidgetSnapshot {
        let now = Date.now
        let site = client.credentials.site
        let inSprint = try await client.search(jql: JiraWidgetSource.sprintJQL, limit: JiraWidgetSource.searchLimit)
        guard let first = inSprint.first else {
            let assigned = try await client.search(jql: JiraWidgetSource.assignedJQL, limit: JiraWidgetSource.issueLimit)
            return JiraWidgetSource.snapshot(issues: assigned, sprint: nil, site: site, now: now)
        }
        return JiraWidgetSource.snapshot(issues: inSprint, sprint: await sprint(of: first.key, client: client, now: now),
                                         site: site, now: now)
    }

    /// The sprint shown above the issues. Not worth failing the widget over:
    /// without it the issues show with no name or end date.
    private func sprint(of issueKey: String, client: JiraClient, now: Date) async -> JiraSprint? {
        if let cached = jiraSprint, cached.issueKey == issueKey, now.timeIntervalSince(cached.askedAt) < 1800,
           cached.sprint.map({ ($0.endDate ?? .distantFuture) > now }) ?? true {
            return cached.sprint
        }
        var sprint = try? await client.activeSprint(ofIssue: issueKey)
        if sprint == nil, let project = JiraQuickCreate.projectKey(from: [issueKey]) {
            sprint = (try? await client.openSprints(projectKey: project)).flatMap(JiraWidgetSource.onlyActive)
        }
        jiraSprint = (issueKey, sprint, now)
        return sprint
    }

    // MARK: - Links from the widgets

    func handle(_ url: URL) {
        switch WidgetLink.action(for: url) {
        case .openRepository(let path):
            let target = URL(fileURLWithPath: path).standardizedFileURL
            if repository.repositoryURL?.standardizedFileURL.path != target.path {
                // A worktree opened from the switcher stays out of the saved list.
                let saved = repository.savedRepositoryURLs.contains { $0.standardizedFileURL.path == target.path }
                repository.open(target, remember: saved)
            }
            showMainWindow()
        case .showClockify:
            showMainWindow()
        case .stopTimer:
            Task { await stopTimer() }
        case .showPullRequests(let list):
            if let list { pullRequests.selection = .list(list) }
            repository.sidebarMode = .pullRequests
            showMainWindow()
            Task { await refreshPullRequests() }
        case nil:
            break
        }
    }

    private func showMainWindow() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            // Every window was closed: opening the running app again is a
            // reopen, like a click on its Dock icon, and SwiftUI makes one.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: -

    /// Calls `onChange` each time something `read` touched changes.
    private func track(_ read: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                onChange()
                self?.track(read, onChange: onChange)
            }
        }
    }
}

/// Takes `githalls://` links before SwiftUI does: left to SwiftUI, a link
/// opens a new window each time.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleGetURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text)
        else { return }
        WidgetPublisher.shared?.handle(url)
    }
}
