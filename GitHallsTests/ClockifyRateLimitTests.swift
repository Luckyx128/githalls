//
//  ClockifyRateLimitTests.swift
//  GitHallsTests
//

import Testing
import Foundation
@testable import GitHalls

/// A folder of its own per test, so nothing touches the user's real budget,
/// queue or catalog.
private func scratchFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "clockify-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A clock the test moves by hand.
private final class Clock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

private func budget(in folder: URL, limit: Int = 30, clock: Clock) -> ClockifyBudget {
    ClockifyBudget(file: ClockifyLockedFile(url: folder.appending(path: "budget.json"), empty: { ClockifyBudget.State() }),
                   limit: limit, now: { clock.now })
}

private extension MockJira {
    func clockify(budget: ClockifyBudget? = nil) -> ClockifyClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockJiraProtocol.self]
        var client = ClockifyClient(apiKey: "key-123", session: URLSession(configuration: configuration), budget: budget)
        client.baseURL = URL(string: "https://\(host)/api/v1")!
        return client
    }
}

private let createdJSON = #"""
{"id":"e1","description":"[SWEB-1]: Fix","timeInterval":{"start":"2026-10-09T13:00:00Z","end":"2026-10-09T14:00:00Z"}}
"""#

private let timerJSON = #"""
{"id":"e2","description":"[SWEB-2]: Timer","timeInterval":{"start":"2026-10-09T13:00:00Z","end":null}}
"""#

private func finished(_ description: String = "[SWEB-1]: Fix") -> ClockifyNewEntry {
    let start = Date(timeIntervalSince1970: 1_791_550_800)
    return ClockifyNewEntry(description: description, start: start, end: start.addingTimeInterval(3600))
}

// MARK: - Budget

struct ClockifyBudgetTests {
    @Test func writesGetTheWholeHour() throws {
        let clock = Clock()
        let budget = budget(in: scratchFolder(), limit: 30, clock: clock)

        for _ in 0..<30 { try budget.take(.write) }

        #expect(budget.remaining == 0)
        #expect(throws: ClockifyError.self) { try budget.take(.write) }
    }

    @Test func pollingLeavesItsReserveToTheUser() throws {
        let clock = Clock()
        let budget = budget(in: scratchFolder(), limit: 30, clock: clock)

        for _ in 0..<(30 - ClockifyBudget.reserve(for: .background)) { try budget.take(.background) }

        #expect(throws: ClockifyError.self) { try budget.take(.background) }
        try budget.take(.interactive)
        try budget.take(.write)
    }

    @Test func anHourLaterTheRequestsComeBack() throws {
        let clock = Clock()
        let budget = budget(in: scratchFolder(), limit: 2, clock: clock)
        try budget.take(.write)
        clock.now += 600
        try budget.take(.write)

        do {
            try budget.take(.write)
            Issue.record("expected the limit")
        } catch ClockifyError.rateLimited(let until) {
            // The oldest of the two frees the first slot.
            #expect(until == clock.now.addingTimeInterval(-600 + 3600))
        }

        clock.now += 3000
        try budget.take(.write)
    }

    @Test func aRefusalFromClockifyBlocksEverything() throws {
        let clock = Clock()
        let budget = budget(in: scratchFolder(), clock: clock)

        budget.block(retryAfter: 120)

        #expect(budget.remaining == 0)
        #expect(budget.nextFree == clock.now.addingTimeInterval(120))
        #expect(throws: ClockifyError.self) { try budget.take(.write) }
        clock.now += 121
        try budget.take(.write)
    }

    @Test func theAppAndTheCommandLineShareOneHour() throws {
        let folder = scratchFolder()
        let clock = Clock()
        let app = budget(in: folder, limit: 3, clock: clock)
        let cli = budget(in: folder, limit: 3, clock: clock)

        try app.take(.write)
        try cli.take(.write)

        #expect(app.remaining == 1)
    }
}

// MARK: - Client

struct ClockifyClientBudgetTests {
    @Test func aSpentHourSendsNothing() async {
        let clock = Clock()
        let budget = budget(in: scratchFolder(), limit: 0, clock: clock)
        let mock = MockJira { _ in MockReply(json: "{}") }

        await #expect(throws: ClockifyError.self) { try await mock.clockify(budget: budget).user() }
        #expect(mock.requests.isEmpty)
    }

    @Test func clockify429BlocksTheBudget() async {
        let clock = Clock()
        let budget = budget(in: scratchFolder(), clock: clock)
        let mock = MockJira { _ in MockReply(status: 429, headers: ["Retry-After": "90"]) }

        do {
            _ = try await mock.clockify(budget: budget).user()
            Issue.record("expected the limit")
        } catch {
            #expect(ClockifyError.isRetryable(error))
        }
        #expect(budget.remaining == 0)
    }

    @Test func onlyPassingTroubleIsRetried() {
        #expect(ClockifyError.isRetryable(ClockifyError.rateLimited(until: .now)))
        #expect(ClockifyError.isRetryable(ClockifyError.http(status: 503, message: nil)))
        #expect(ClockifyError.isRetryable(URLError(.notConnectedToInternet)))
        #expect(!ClockifyError.isRetryable(ClockifyError.http(status: 400, message: "Project is archived")))
        #expect(!ClockifyError.isRetryable(ClockifyError.unauthorized))
    }
}

// MARK: - Outbox

struct ClockifyOutboxTests {
    @Test func sendsAtOnceWhenItCan() async throws {
        let outbox = ClockifyOutbox(directory: scratchFolder())
        let mock = MockJira { _ in MockReply(status: 201, json: createdJSON) }

        let result = try await outbox.submit([.add(finished())], workspaceID: "w1", userID: "u1", client: mock.clockify())

        #expect(result.created.map(\.id) == ["e1"])
        #expect(result.queued.isEmpty)
        #expect(outbox.all.isEmpty)
    }

    @Test func keepsWhatTheLimitStopped() async throws {
        let outbox = ClockifyOutbox(directory: scratchFolder())
        let mock = MockJira { _ in MockReply(status: 429) }

        let result = try await outbox.submit([.stop(end: .now), .add(finished())], workspaceID: "w1", userID: "u1",
                                             client: mock.clockify())

        #expect(result.queued.count == 2)
        #expect(outbox.all.map(\.action) == result.queued.map(\.action))
        #expect(outbox.all.first?.lastError != nil)
    }

    @Test func aRefusedEntryIsNotKept() async {
        let outbox = ClockifyOutbox(directory: scratchFolder())
        let mock = MockJira { _ in MockReply(status: 400, json: #"{"message":"Project is archived"}"#) }

        await #expect(throws: ClockifyError.self) {
            _ = try await outbox.submit([.add(finished())], workspaceID: "w1", userID: "u1", client: mock.clockify())
        }
        #expect(outbox.all.isEmpty)
    }

    @Test func newWritesQueueBehindWaitingOnes() async throws {
        let clock = Clock()
        let outbox = ClockifyOutbox(directory: scratchFolder())
        let spent = budget(in: scratchFolder(), limit: 0, clock: clock)
        let mock = MockJira { _ in MockReply(status: 201, json: createdJSON) }
        outbox.append([ClockifyPendingWrite(action: .add(finished("first")), workspaceID: "w1", userID: "u1", queuedAt: .now)])

        let result = try await outbox.submit([.add(finished("second"))], workspaceID: "w1", userID: "u1",
                                             client: mock.clockify(budget: spent))

        #expect(result.queued.count == 1)
        #expect(outbox.all.compactMap { if case .add(let entry) = $0.action { entry.description } else { nil } }
                == ["first", "second"])
        #expect(mock.requests.isEmpty)
    }

    @Test func flushSendsInOrderAndSetsRefusalsAside() async throws {
        let outbox = ClockifyOutbox(directory: scratchFolder())
        let mock = MockJira { sent in
            (sent.json?["description"] as? String) == "bad"
                ? MockReply(status: 400, json: #"{"message":"Project is archived"}"#)
                : MockReply(status: 201, json: createdJSON)
        }
        outbox.append(["one", "bad", "two"].map {
            ClockifyPendingWrite(action: .add(finished($0)), workspaceID: "w1", userID: "u1", queuedAt: .now)
        })

        let report = await outbox.flush(client: mock.clockify())

        #expect(report == ClockifyOutbox.FlushReport(sent: 2, rejected: 1, stoppedBy: nil))
        #expect(mock.requests.compactMap { $0.json?["description"] as? String } == ["one", "bad", "two"])
        #expect(outbox.all.count == 1)
        #expect(outbox.all.first?.rejected == true)
        #expect(outbox.waiting.isEmpty)
    }

    @Test func flushStopsAtTheLimit() async {
        let outbox = ClockifyOutbox(directory: scratchFolder())
        let mock = MockJira { _ in MockReply(status: 429) }
        outbox.append(["one", "two"].map {
            ClockifyPendingWrite(action: .add(finished($0)), workspaceID: "w1", userID: "u1", queuedAt: .now)
        })

        let report = await outbox.flush(client: mock.clockify())

        #expect(report.sent == 0)
        #expect(report.stoppedBy != nil)
        #expect(mock.requests.count == 1)
        #expect(outbox.waiting.count == 2)
    }

    @Test func aQueuedTimerStoppedBecomesOneEntry() {
        let outbox = ClockifyOutbox(directory: scratchFolder())
        var timer = finished()
        timer.end = nil
        let write = ClockifyPendingWrite(action: .add(timer), workspaceID: "w1", userID: "u1", queuedAt: .now)
        outbox.append([write])

        #expect(outbox.finishQueuedTimer(id: write.id, end: timer.start.addingTimeInterval(1800)))

        #expect(outbox.pendingEntries(workspaceID: "w1").first?.end == timer.start.addingTimeInterval(1800))
        #expect(!outbox.finishQueuedTimer(id: write.id, end: .now))
    }

    @Test func queuedEntriesCountAsLoggedForAnImport() {
        let outbox = ClockifyOutbox(directory: scratchFolder())
        let entry = finished()
        outbox.append([ClockifyPendingWrite(action: .add(entry), workspaceID: "w1", userID: "u1", queuedAt: .now)])

        let again = TimesheetEntry(issue: "SWEB-1", note: "Fix", start: entry.start, end: entry.end!)

        #expect(Timesheet.verdict(for: again, existing: outbox.pendingEntries(workspaceID: "w1")) == .alreadyLogged)
        #expect(outbox.pendingEntries(workspaceID: "w2").isEmpty)
    }
}

// MARK: - Catalog

struct ClockifyCatalogCacheTests {
    private func file(_ folder: URL) -> ClockifyLockedFile<[String: ClockifyCatalogCache.Stored]> {
        ClockifyLockedFile(url: folder.appending(path: "catalog.json"), empty: { [:] })
    }

    @Test func asksOnceWhileFresh() async throws {
        let folder = scratchFolder()
        let clock = Clock()
        let cache = ClockifyCatalogCache(apiKey: "k1", file: file(folder))
        cache.now = { clock.now }
        var asked = 0

        for _ in 0..<2 {
            _ = try await cache.value("tags", maxAge: 60) { asked += 1; return ["a"] }
        }
        #expect(asked == 1)

        clock.now += 61
        _ = try await cache.value("tags", maxAge: 60) { asked += 1; return ["a"] }
        #expect(asked == 2)
    }

    @Test func anotherKeyDoesNotReadIt() async throws {
        let folder = scratchFolder()
        let first = ClockifyCatalogCache(apiKey: "k1", file: file(folder))
        let second = ClockifyCatalogCache(apiKey: "k2", file: file(folder))

        first.store(["mine"], "tags")

        #expect((second.cached("tags", maxAge: 60) as [String]?) == nil)
        #expect(!(try String(contentsOf: folder.appending(path: "catalog.json"), encoding: .utf8)).contains("k1"))
        first.clear()
        #expect((first.cached("tags", maxAge: 60) as [String]?) == nil)
    }
}

// MARK: - View model

@MainActor
struct ClockifyViewModelQueueTests {
    private func model(_ mock: MockJira, budget: ClockifyBudget? = nil) -> (ClockifyViewModel, ClockifyOutbox) {
        let folder = scratchFolder()
        let viewModel = ClockifyViewModel()
        let client = mock.clockify(budget: budget)
        let outbox = ClockifyOutbox(directory: folder)
        viewModel.makeClient = { client }
        viewModel.outbox = outbox
        viewModel.makeCatalog = { ClockifyCatalogCache(apiKey: $0, file: ClockifyLockedFile(
            url: folder.appending(path: "catalog.json"), empty: { [:] })) }
        return (viewModel, outbox)
    }

    /// Answers the load: user, workspaces, projects, tags, no running timer.
    private static func loading(_ sent: SentRequest) -> MockReply? {
        switch sent.path {
        case "/api/v1/user": MockReply(json: #"{"id":"u1","name":"Erik","activeWorkspace":"w1"}"#)
        case "/api/v1/workspaces": MockReply(json: #"[{"id":"w1","name":"Work"}]"#)
        case "/api/v1/workspaces/w1/projects", "/api/v1/workspaces/w1/tags": MockReply(json: "[]")
        case "/api/v1/workspaces/w1/user/u1/time-entries" where sent.method == "GET": MockReply(json: "[]")
        default: nil
        }
    }

    @Test func timeThatHitsTheLimitIsKeptAndSaidSo() async {
        let mock = MockJira { Self.loading($0) ?? MockReply(status: 429) }
        let (viewModel, outbox) = model(mock)
        await viewModel.load()

        let ok = await viewModel.addTime(finished())

        #expect(ok)
        #expect(viewModel.lastWriteQueued)
        #expect(viewModel.errorMessage == nil)
        #expect(outbox.waiting.count == 1)
        #expect(viewModel.pending.count == 1)
    }

    @Test func aSecondLaunchReadsTheCatalogFromDisk() async {
        let mock = MockJira { Self.loading($0) ?? MockReply(status: 500) }
        let (first, _) = model(mock)
        await first.load()
        let afterFirst = mock.requests.count

        let second = ClockifyViewModel()
        second.makeClient = first.makeClient
        second.makeCatalog = first.makeCatalog
        second.outbox = first.outbox
        await second.load()

        #expect(second.user?.id == "u1")
        // Only the running timer is asked again.
        #expect(mock.requests.count == afterFirst + 1)
    }

    @Test func aTimerStartedOverTheLimitRunsHereAndEndsAsOneEntry() async {
        let mock = MockJira { Self.loading($0) ?? MockReply(status: 429) }
        let (viewModel, outbox) = model(mock)
        await viewModel.load()

        #expect(await viewModel.startTimer(finished()))
        #expect(viewModel.running?.id.hasPrefix(ClockifyViewModel.queuedTimerPrefix) == true)

        #expect(await viewModel.stopTimer())
        #expect(viewModel.running == nil)
        #expect(outbox.waiting.count == 1)
        #expect(outbox.pendingEntries(workspaceID: "w1").count == 1)
    }

    @Test func theQueueSaysWhatRuns() {
        var timer = finished()
        timer.end = nil
        let start = ClockifyPendingWrite(action: .add(timer), workspaceID: "w1", userID: "u1", queuedAt: .now)
        let stop = ClockifyPendingWrite(action: .stop(end: .now), workspaceID: "w1", userID: "u1", queuedAt: .now)
        let logged = ClockifyPendingWrite(action: .add(finished()), workspaceID: "w1", userID: "u1", queuedAt: .now)

        #expect(ClockifyViewModel.runningFromQueue([logged], current: nil) == nil)
        #expect(ClockifyViewModel.runningFromQueue([start], current: nil)??.id == ClockifyViewModel.queuedTimerPrefix + start.id.uuidString)
        #expect(ClockifyViewModel.runningFromQueue([start, stop], current: nil) == .some(nil))
    }
}
