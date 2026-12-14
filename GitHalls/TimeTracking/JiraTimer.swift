//
//  JiraTimer.swift
//  GitHalls
//

import Foundation
import Observation

/// A timer kept by the app, because Jira has none: Stop logs the time on the
/// issue as a worklog (its Time tracking). The running timer and any log Jira
/// refused are kept in UserDefaults, so quitting the app loses neither.
@MainActor
@Observable
final class JiraTimer {
    struct Running: Codable, Equatable {
        var issueKey: String
        var summary: String
        var start: Date

        /// "SWEB-1 · Summary", for the pill, the menu bar and the widget.
        var description: String { summary.isEmpty ? issueKey : "\(issueKey) · \(summary)" }
    }

    /// Time stopped but not logged yet: Jira could not be reached or said no.
    struct Unsent: Codable, Equatable, Identifiable {
        var id = UUID()
        var issueKey: String
        var start: Date
        var seconds: Int
        var lastError: String?
    }

    private(set) var running: Running? { didSet { save(running, as: Self.runningKey) } }
    private(set) var unsent: [Unsent] = [] { didSet { save(unsent, as: Self.unsentKey) } }
    private(set) var isWriting = false
    var errorMessage: String?

    /// Moves every 30 seconds while the timer runs, for the menu bar's clock.
    private(set) var menuBarNow = Date.now

    /// Told about each stretch Stop logs (a minute or more), whether Jira took
    /// it or kept it to send again: the time also goes to Clockify from here.
    var onLogged: ((Running, _ seconds: Int) async -> Void)?

    var makeClient: () -> JiraClient? = { JiraCredentialsStore.current.map { JiraClient(credentials: $0) } }
    var defaults: UserDefaults
    var now: () -> Date = { .now }

    var isConfigured: Bool { makeClient() != nil }

    private var loggedTodayCache: (fetchedAt: Date, day: Date, seconds: TimeInterval)?
    private var watchTask: Task<Void, Never>?

    private static let runningKey = "jiraTimer.running"
    private static let unsentKey = "jiraTimer.unsent"
    /// Jira's smallest worklog.
    static let minimumSeconds = 60

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        running = Self.load(Running.self, from: defaults, key: Self.runningKey)
        unsent = Self.load([Unsent].self, from: defaults, key: Self.unsentKey) ?? []
    }

    func isTiming(_ key: String) -> Bool { running?.issueKey == key }

    /// Starts timing `key`. A timer on another issue is stopped and logged
    /// first; one on the same issue keeps running.
    @discardableResult
    func start(key: String, summary: String) async -> Bool {
        if let running {
            if running.issueKey == key { return true }
            guard await stop() else { return false }
        }
        running = Running(issueKey: key, summary: summary, start: now())
        menuBarNow = now()
        return true
    }

    /// Stops the timer and logs its time on the issue, to the nearest minute.
    /// Less than a minute is dropped: Jira takes nothing shorter. When Jira
    /// cannot take it, it is kept to send again and false comes back.
    @discardableResult
    func stop() async -> Bool {
        guard let running else { return true }
        self.running = nil
        let seconds = Self.loggedSeconds(from: running.start, to: now())
        guard seconds >= Self.minimumSeconds else { return true }
        let sent = await send(Unsent(issueKey: running.issueKey, start: running.start, seconds: seconds))
        await onLogged?(running, seconds)
        return sent
    }

    /// Tries again what Jira did not take.
    func sendUnsent() async {
        for item in unsent {
            unsent.removeAll { $0.id == item.id }
            _ = await send(item)
        }
    }

    func discard(_ item: Unsent) {
        unsent.removeAll { $0.id == item.id }
    }

    /// Seconds logged today on any issue, the part before midnight left out.
    /// Jira is asked at most every five minutes, and again after a stop. Nil
    /// when it never answered.
    func loggedToday(calendar: Calendar = .current) async -> TimeInterval? {
        guard let client = makeClient() else { return nil }
        let now = now()
        let day = calendar.startOfDay(for: now)
        if let cache = loggedTodayCache, cache.day == day, now.timeIntervalSince(cache.fetchedAt) < 300 {
            return cache.seconds
        }
        guard let logs = try? await client.myWorklogs(from: day, to: now) else { return loggedTodayCache?.seconds }
        let seconds = logs.reduce(0.0) { total, item in
            guard let start = item.worklog.started, let end = item.worklog.end else { return total }
            return total + max(0, min(end, now).timeIntervalSince(max(start, day)))
        }
        loggedTodayCache = (now, day, seconds)
        return seconds
    }

    /// The menu bar clock's tick, and a retry of unsent time every few minutes.
    /// Calling it again does nothing.
    func startWatching() {
        guard watchTask == nil, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        watchTask = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                if self.running != nil { self.menuBarNow = .now }
                ticks += 1
                if ticks % 10 == 0, !self.unsent.isEmpty { await self.sendUnsent() }
            }
        }
    }

    nonisolated static func loggedSeconds(from start: Date, to end: Date) -> Int {
        Int((end.timeIntervalSince(start) / 60).rounded()) * 60
    }

    // MARK: - Pieces

    private func send(_ item: Unsent) async -> Bool {
        guard let client = makeClient() else {
            keep(item, error: JiraCredentialsError.missing.localizedDescription)
            return false
        }
        isWriting = true
        defer { isWriting = false }
        do {
            _ = try await client.addWorklog(key: item.issueKey, seconds: item.seconds, started: item.start)
            loggedTodayCache = nil
            errorMessage = nil
            return true
        } catch {
            keep(item, error: error.localizedDescription)
            return false
        }
    }

    private func keep(_ item: Unsent, error: String) {
        var item = item
        item.lastError = error
        unsent.append(item)
        errorMessage = "\(item.issueKey): \(error)"
    }

    private func save<Value: Encodable>(_ value: Value?, as key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func load<Value: Decodable>(_ type: Value.Type, from defaults: UserDefaults, key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
