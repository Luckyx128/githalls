//
//  TimeTracker.swift
//  GitHalls
//

import Foundation
import Observation

/// Where time goes: Jira's Time tracking (worklogs) unless Clockify is chosen
/// in Settings › Clockify.
enum TimeTrackingPreferences {
    private static let useClockifyKey = "timeTrackingUsesClockify"

    static var useClockify: Bool {
        get { UserDefaults.standard.bool(forKey: useClockifyKey) }
        set { UserDefaults.standard.set(newValue, forKey: useClockifyKey) }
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

    private var watching = false

    init(clockify: ClockifyViewModel, jira: JiraTimer, usesClockify: Bool = TimeTrackingPreferences.useClockify) {
        self.clockify = clockify
        self.jira = jira
        self.usesClockify = usesClockify
    }

    /// "Jira" or "Clockify", for labels and help.
    var serviceName: String { usesClockify ? "Clockify" : "Jira" }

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

    /// Writes waiting and refused, for the menu bar's warning line.
    var backlog: (waiting: Int, refused: Int) {
        if usesClockify {
            let refused = clockify.pending.filter(\.rejected).count
            return (clockify.pending.count - refused, refused)
        }
        return (0, jira.unsent.count)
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
    }

    func loggedToday(now: Date = .now) async -> TimeInterval? {
        usesClockify ? await clockify.loggedToday(now: now) : await jira.loggedToday()
    }
}
