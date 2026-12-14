//
//  TimeTracker.swift
//  GitHalls
//

import Foundation
import Observation

/// Where time goes: Jira's Time tracking (worklogs) unless Clockify is chosen
/// in Settings › Clockify, and a copy to Clockify when asked for.
enum TimeTrackingPreferences {
    private static let useClockifyKey = "timeTrackingUsesClockify"
    private static let alsoClockifyKey = "timeTrackingAlsoClockify"

    static var useClockify: Bool {
        get { UserDefaults.standard.bool(forKey: useClockifyKey) }
        set { UserDefaults.standard.set(newValue, forKey: useClockifyKey) }
    }

    /// Time logged in Jira goes to Clockify too, so both keep the record.
    static var alsoClockify: Bool {
        get { UserDefaults.standard.bool(forKey: alsoClockifyKey) }
        set { UserDefaults.standard.set(newValue, forKey: alsoClockifyKey) }
    }
}

/// The timer the toolbar, the menu bar, the widget and the branch offer use,
/// whichever service keeps the time.
@MainActor
@Observable
final class TimeTracker {
    /// What a running timer shows, from either service.
    struct Running: Equatable {
        var description: String
        var start: Date
        var issueKey: String?
    }

    let clockify: ClockifyViewModel
    let jira: JiraTimer

    var usesClockify: Bool {
        didSet {
            TimeTrackingPreferences.useClockify = usesClockify
            if watching { startWatching() }
        }
    }

    /// With Jira keeping the time, each stretch logged there is also added to
    /// Clockify as a finished entry.
    var alsoClockify: Bool {
        didSet {
            TimeTrackingPreferences.alsoClockify = alsoClockify
            if watching { startWatching() }
        }
    }

    private var watching = false
    private var clockifyOutboxTask: Task<Void, Never>?

    init(clockify: ClockifyViewModel, jira: JiraTimer,
         usesClockify: Bool = TimeTrackingPreferences.useClockify,
         alsoClockify: Bool = TimeTrackingPreferences.alsoClockify) {
        self.clockify = clockify
        self.jira = jira
        self.usesClockify = usesClockify
        self.alsoClockify = alsoClockify
        jira.onLogged = { [weak self] running, seconds in
            await self?.copyToClockify(running, seconds: seconds)
        }
    }

    /// "Jira" or "Clockify", for labels and help.
    var serviceName: String { usesClockify ? "Clockify" : "Jira" }

    /// Jira keeps the time and Clockify gets a copy.
    var copiesToClockify: Bool { !usesClockify && alsoClockify }

    /// "Jira and Clockify" when both get the time, for the issue offer.
    var destinationName: String { copiesToClockify ? "Jira and Clockify" : serviceName }

    var isConfigured: Bool { usesClockify ? clockify.isConfigured : jira.isConfigured }

    var running: Running? {
        if usesClockify {
            return clockify.running.map {
                Running(description: $0.description, start: $0.start, issueKey: JiraIssueKey.find(in: $0.description))
            }
        }
        return jira.running.map { Running(description: $0.description, start: $0.start, issueKey: $0.issueKey) }
    }

    var isWriting: Bool { usesClockify ? clockify.isWriting : jira.isWriting }

    var menuBarNow: Date { usesClockify ? clockify.menuBarNow : jira.menuBarNow }

    /// Writes waiting and refused, for the menu bar's warning line:
    /// "2 waiting for Clockify · 1 not logged in Jira".
    var backlogLines: [String] {
        var lines: [String] = []
        if usesClockify || copiesToClockify {
            let refused = clockify.pending.filter(\.rejected).count
            let waiting = clockify.pending.count - refused
            if waiting > 0 { lines.append("\(waiting) waiting for Clockify") }
            if refused > 0 { lines.append("\(refused) not logged in Clockify") }
        }
        if !usesClockify, !jira.unsent.isEmpty {
            lines.append("\(jira.unsent.count) not logged in Jira")
        }
        return lines
    }

    /// Something was refused, not only kept for later.
    var backlogHasRefusals: Bool {
        ((usesClockify || copiesToClockify) && clockify.pending.contains(where: \.rejected))
            || (!usesClockify && !jira.unsent.isEmpty)
    }

    func isTiming(_ key: String) -> Bool {
        if usesClockify { return JiraIssueKey.mentions(key, in: clockify.running?.description ?? "") }
        return jira.isTiming(key)
    }

    @discardableResult
    func start(key: String, summary: String) async -> Bool {
        if usesClockify {
            await clockify.load()
            return await clockify.startTimer(await clockify.draft(key: key, summary: summary))
        }
        return await jira.start(key: key, summary: summary)
    }

    @discardableResult
    func stop() async -> Bool {
        usesClockify ? await clockify.stopTimer() : await jira.stop()
    }

    /// Asks again what runs; only Clockify can change behind the app's back.
    func refresh(force: Bool = false) async {
        if usesClockify {
            await clockify.load()
            await clockify.refreshRunning(force: force)
        } else if !jira.unsent.isEmpty {
            await jira.sendUnsent()
        }
    }

    /// Clockify is only watched when it keeps the time: each look spends
    /// its hourly allowance.
    func startWatching() {
        watching = true
        if usesClockify { clockify.startWatchingRunning() }
        jira.startWatching()
        watchClockifyOutbox()
    }

    /// The copies Clockify's hourly limit held back go out from here, once a
    /// minute; nothing is asked of Clockify while none wait.
    private func watchClockifyOutbox() {
        guard copiesToClockify, !usesClockify else {
            clockifyOutboxTask?.cancel()
            clockifyOutboxTask = nil
            return
        }
        guard clockifyOutboxTask == nil,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        clockifyOutboxTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.clockify.refreshPending()
                if self.clockify.pending.contains(where: { !$0.rejected }) {
                    if self.clockify.user == nil { await self.clockify.load() }
                    await self.clockify.sendPending()
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Adds a stretch Jira got to Clockify too, named and filed the way the
    /// Clockify timer would: "[KEY]: summary", in the project and task the
    /// issue maps to. The hourly limit only delays it.
    func copyToClockify(_ running: JiraTimer.Running, seconds: Int) async {
        guard copiesToClockify, clockify.isConfigured else { return }
        if clockify.user == nil { await clockify.load() }
        let draft = await clockify.draft(key: running.issueKey, summary: running.summary)
        let entry = Self.clockifyEntry(draft, for: running, seconds: seconds)
        if !(await clockify.addTime(entry)) {
            jira.errorMessage = "Clockify: \(clockify.errorMessage ?? "the time was not logged there.")"
        }
    }

    /// The draft with the stretch's own start and end.
    nonisolated static func clockifyEntry(_ draft: ClockifyNewEntry, for running: JiraTimer.Running,
                                          seconds: Int) -> ClockifyNewEntry {
        var entry = draft
        if running.summary.isEmpty { entry.description = "[\(running.issueKey)]" }
        entry.start = running.start
        entry.end = running.start.addingTimeInterval(TimeInterval(seconds))
        return entry
    }

    func loggedToday(now: Date = .now) async -> TimeInterval? {
        usesClockify ? await clockify.loggedToday(now: now) : await jira.loggedToday()
    }
}
