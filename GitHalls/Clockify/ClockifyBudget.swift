//
//  ClockifyBudget.swift
//  GitHalls
//

import Foundation

/// How much a request matters when the hour is nearly spent. Writes carry the
/// user's time and get the last requests; polling gives up first.
enum ClockifyRequestPriority: Int, Codable, Comparable {
    /// Nobody is waiting: is a timer running, how much was logged today.
    case background
    /// The user opened something: the catalog, the tasks of a project.
    case interactive
    /// Time going to Clockify.
    case write

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The free plan's 30 requests an hour, per workspace, counted on our side so
/// Clockify never has to refuse one. A sliding hour of what was sent, kept in
/// a file the app and `githalls clockify` share.
final class ClockifyBudget {
    struct State: Codable, Equatable {
        var sent: [Date] = []
        /// Clockify refused one anyway (another app spent the hour): nothing
        /// goes before this.
        var blockedUntil: Date?
    }

    static let hourlyLimit = 30
    static let window: TimeInterval = 3600

    /// What a 429 without `Retry-After` costs: long enough not to hammer it,
    /// short enough that queued time does not wait the whole hour.
    static let defaultBlock: TimeInterval = 600

    /// Requests left untouched by each priority. Polling stops while 12 are
    /// left, opening forms while 3 are: those are for the time itself.
    static func reserve(for priority: ClockifyRequestPriority) -> Int {
        switch priority {
        case .background: 12
        case .interactive: 3
        case .write: 0
        }
    }

    static let shared = ClockifyBudget(
        file: ClockifyLockedFile(url: ClockifyStore.directory.appending(path: "budget.json"), empty: { State() })
    )

    private let file: ClockifyLockedFile<State>
    private let limit: Int
    var now: () -> Date

    init(file: ClockifyLockedFile<State>, limit: Int = hourlyLimit, now: @escaping () -> Date = { .now }) {
        self.file = file
        self.limit = limit
        self.now = now
    }

    /// Spends one request of the hour, or throws `rateLimited` with when this
    /// priority may try again.
    func take(_ priority: ClockifyRequestPriority) throws {
        let now = now()
        let limit = limit
        try file.update { state in
            state.sent.removeAll { now.timeIntervalSince($0) >= Self.window }
            if let blocked = state.blockedUntil {
                if blocked > now { throw ClockifyError.rateLimited(until: blocked) }
                state.blockedUntil = nil
            }

            let usable = limit - Self.reserve(for: priority)
            guard state.sent.count < usable else {
                // The request that frees a slot for this priority is the one
                // `count - usable` places from the oldest.
                let sorted = state.sent.sorted()
                guard usable > 0, !sorted.isEmpty else { throw ClockifyError.rateLimited(until: now.addingTimeInterval(Self.window)) }
                let freeing = sorted[min(sorted.count - 1, sorted.count - usable)]
                throw ClockifyError.rateLimited(until: freeing.addingTimeInterval(Self.window))
            }
            state.sent.append(now)
        }
    }

    /// Clockify said 429: nothing more until it says so, or for a while.
    func block(retryAfter: TimeInterval?) {
        let until = now().addingTimeInterval(retryAfter ?? Self.defaultBlock)
        file.update { $0.blockedUntil = max($0.blockedUntil ?? until, until) }
    }

    /// Requests left in the sliding hour, whatever the priority.
    var remaining: Int {
        let now = now()
        let state = file.read()
        if let blocked = state.blockedUntil, blocked > now { return 0 }
        return max(0, limit - state.sent.filter { now.timeIntervalSince($0) < Self.window }.count)
    }

    /// When the next request of the hour frees up; nil when one is free now.
    var nextFree: Date? {
        let now = now()
        let state = file.read()
        if let blocked = state.blockedUntil, blocked > now { return blocked }
        let recent = state.sent.filter { now.timeIntervalSince($0) < Self.window }.sorted()
        guard recent.count >= limit, let oldest = recent.first else { return nil }
        return oldest.addingTimeInterval(Self.window)
    }
}
