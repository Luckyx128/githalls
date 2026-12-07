//
//  WidgetShared.swift
//  GitHalls
//
//  Built into both the app and the widget extension. The app is the only one
//  that talks to git and Clockify; it writes what the widgets show as JSON in
//  the App Group container, and the widgets only read it.
//

import Foundation

/// The widget kinds, as `WidgetCenter` reloads them.
nonisolated enum WidgetKind {
    static let clockify = "ClockifyTimer"
    static let repositories = "Repositories"
    static let pullRequests = "PullRequests"
}

/// The running Clockify timer and the time logged today.
nonisolated struct ClockifyWidgetSnapshot: Codable, Equatable {
    struct Running: Codable, Equatable {
        var description: String
        var projectName: String?
        var start: Date
    }

    /// False until an API key is saved in Settings › Clockify.
    var isConnected: Bool
    var running: Running?
    /// Midnight of the day `loggedToday` counts.
    var day: Date
    /// Finished entries of `day`, the running one left out: the widget counts
    /// that one itself, so the total moves without a reload.
    var loggedToday: TimeInterval
    var updatedAt: Date

    /// What was logged on the day of `date`; zero once that day is over.
    func logged(on date: Date, calendar: Calendar = .current) -> TimeInterval {
        calendar.isDate(day, inSameDayAs: date) ? loggedToday : 0
    }

    /// Where a count-up `Text(_, style: .timer)` starts for the day's total,
    /// running timer included: back by what was already logged.
    func totalTimerStart(on date: Date, calendar: Calendar = .current) -> Date? {
        guard let running else { return nil }
        let startOfDay = calendar.startOfDay(for: date)
        return max(running.start, startOfDay).addingTimeInterval(-logged(on: date, calendar: calendar))
    }

    /// The same snapshot without the time it was written, to tell whether
    /// anything a widget shows has changed.
    var content: ClockifyWidgetSnapshot {
        var copy = self
        copy.updatedAt = .distantPast
        return copy
    }
}

/// The saved repositories, most recently opened first, the open one on top.
nonisolated struct RepositoriesWidgetSnapshot: Codable, Equatable {
    struct Repository: Codable, Equatable, Identifiable {
        var path: String
        var name: String
        /// Nil for a detached HEAD.
        var branch: String?
        var changedFiles: Int
        /// Nil when the branch has no upstream.
        var ahead: Int?
        var behind: Int?
        /// Open in the GitHalls window.
        var isOpen: Bool

        var id: String { path }
        var isClean: Bool { changedFiles == 0 && (ahead ?? 0) == 0 && (behind ?? 0) == 0 }
    }

    var repositories: [Repository]
    var updatedAt: Date

    var content: RepositoriesWidgetSnapshot {
        var copy = self
        copy.updatedAt = .distantPast
        return copy
    }
}

/// Open pull requests on GitHub, for every account logged in to `gh`: the
/// ones waiting for the user's review, and the user's own.
nonisolated struct PullRequestsWidgetSnapshot: Codable, Equatable {
    struct PullRequest: Codable, Equatable, Identifiable {
        enum Review: String, Codable {
            case approved, changesRequested, required, none
        }

        enum Checks: String, Codable {
            case success, failure, pending
        }

        var url: String
        var number: Int
        var title: String
        /// "WS-MTRGO-2.0", without the owner.
        var repository: String
        var author: String?
        var isDraft: Bool
        var review: Review
        /// Nil when the head commit has no checks.
        var checks: Checks?
        var updatedAt: Date

        var id: String { url }
    }

    /// False when `gh` is missing or logged in to no account.
    var isAvailable: Bool
    /// Newest first, at most twenty of each.
    var toReview: [PullRequest]
    var mine: [PullRequest]
    /// How many there are in all; the lists stop at twenty.
    var toReviewCount: Int
    var mineCount: Int
    var updatedAt: Date

    var content: PullRequestsWidgetSnapshot {
        var copy = self
        copy.updatedAt = .distantPast
        return copy
    }
}

/// Reads and writes the snapshots in the App Group container. The group comes
/// from the `GitHallsAppGroup` Info.plist key, which carries the team prefix
/// the build was signed with.
nonisolated enum WidgetSnapshotStore {
    static let clockifyFile = "clockify.json"
    static let repositoriesFile = "repositories.json"
    static let pullRequestsFile = "pull-requests.json"

    static var groupID: String? {
        Bundle.main.object(forInfoDictionaryKey: "GitHallsAppGroup") as? String
    }

    static var containerURL: URL? {
        groupID.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }

    static func read<Value: Decodable>(_ type: Value.Type, from file: String) -> Value? {
        guard let url = containerURL?.appending(path: file),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? decoder.decode(type, from: data)
    }

    @discardableResult
    static func write(_ value: some Encodable, to file: String) -> Bool {
        guard let url = containerURL?.appending(path: file),
              let data = try? encoder.encode(value)
        else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// What a widget asks of the app. A button posts a Darwin notification the
/// running app listens for; a tap opens a `githalls://` link, which also
/// launches the app when it is closed.
nonisolated enum WidgetLink {
    static let scheme = "githalls"
    static let stopTimerNotification = "luckxy.tech.GitHalls.widget.stopTimer"

    enum Action: Equatable {
        case openRepository(path: String)
        case showClockify
        case stopTimer
    }

    static func openRepository(_ path: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: path)]
        return components.url!
    }

    static let showClockify = URL(string: "\(scheme)://clockify")!
    static let stopTimer = URL(string: "\(scheme)://clockify/stop")!

    static func action(for url: URL) -> Action? {
        guard url.scheme == scheme else { return nil }
        switch url.host {
        case "open":
            let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "path" }?.value
            return path.map { .openRepository(path: $0) }
        case "clockify":
            return url.path == "/stop" ? .stopTimer : .showClockify
        default:
            return nil
        }
    }

    static func postStopTimer() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(stopTimerNotification as CFString), nil, nil, true
        )
    }
}
