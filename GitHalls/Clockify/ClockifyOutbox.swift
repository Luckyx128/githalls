//
//  ClockifyOutbox.swift
//  GitHalls
//

import Foundation

/// A write Clockify has not taken yet: the hour's limit was spent, Clockify
/// was down, or there was no network. Kept on disk until it goes.
struct ClockifyPendingWrite: Codable, Identifiable, Equatable {
    enum Action: Codable, Equatable {
        /// Logs time, or starts a timer when the entry has no end.
        case add(ClockifyNewEntry)
        /// Stops whatever timer runs, at the moment the user pressed Stop.
        case stop(end: Date)
    }

    var id = UUID()
    var action: Action
    let workspaceID: String
    let userID: String
    var queuedAt: Date
    /// Why the last attempt did not go.
    var lastError: String?
    /// Clockify refused the entry itself: it waits for the user to send it
    /// again or let it go, instead of being retried forever.
    var rejected = false

    /// What a list shows: the entry's text and its time.
    var summary: String {
        switch action {
        case .add(let entry):
            let text = entry.description.isEmpty ? "No description" : entry.description
            guard let end = entry.end else { return "Start timer: \(text)" }
            return "\(text) · \(ClockifyViewModel.clock(end.timeIntervalSince(entry.start)))"
        case .stop:
            return "Stop the running timer"
        }
    }
}

/// The writes waiting for Clockify, in the order they were made — a timer stop
/// has to follow the start it ends. The app and `githalls clockify` share it.
final class ClockifyOutbox {
    struct Submitted {
        /// What Clockify answered for the writes that went now.
        var created: [ClockifyTimeEntry] = []
        /// The ones left for later.
        var queued: [ClockifyPendingWrite] = []
    }

    struct FlushReport: Equatable {
        var sent = 0
        var rejected = 0
        /// Why sending stopped with writes still waiting.
        var stoppedBy: String?
    }

    static let shared = ClockifyOutbox(directory: ClockifyStore.directory)

    private let file: ClockifyLockedFile<[ClockifyPendingWrite]>
    private let flushLockURL: URL
    var now: () -> Date = { .now }

    init(directory: URL) {
        file = ClockifyLockedFile(url: directory.appending(path: "outbox.json"), empty: { [] })
        flushLockURL = directory.appending(path: "flush.lock")
    }

    var all: [ClockifyPendingWrite] { file.read() }

    /// Writes that will still go without the user doing anything.
    var waiting: [ClockifyPendingWrite] { all.filter { !$0.rejected } }

    func append(_ writes: [ClockifyPendingWrite]) {
        guard !writes.isEmpty else { return }
        file.update { $0 += writes }
    }

    func remove(id: UUID) {
        file.update { $0.removeAll { $0.id == id } }
    }

    /// A rejected write the user wants tried again.
    func retry(id: UUID) {
        file.update { writes in
            guard let index = writes.firstIndex(where: { $0.id == id }) else { return }
            writes[index].rejected = false
            writes[index].lastError = nil
        }
    }

    /// A timer whose start never reached Clockify, stopped: one finished entry
    /// instead of a start and a stop. False when the start went meanwhile.
    func finishQueuedTimer(id: UUID, end: Date) -> Bool {
        file.update { writes in
            guard let index = writes.firstIndex(where: { $0.id == id }),
                  case .add(var entry) = writes[index].action, entry.end == nil
            else { return false }
            entry.end = max(end, entry.start.addingTimeInterval(1))
            writes[index].action = .add(entry)
            return true
        }
    }

    /// Entries with an end that wait here, as Clockify would list them — so a
    /// second import or today's total counts them too.
    func pendingEntries(workspaceID: String) -> [ClockifyTimeEntry] {
        all.compactMap { write in
            guard write.workspaceID == workspaceID, case .add(let entry) = write.action, let end = entry.end else { return nil }
            return ClockifyTimeEntry(id: write.id.uuidString, description: entry.description, projectID: entry.projectID,
                                     taskID: entry.taskID, tagIDs: entry.tagIDs, start: entry.start, end: end)
        }
    }

    // MARK: - Sending

    /// Sends the writes in order, now if it can. Behind writes already waiting
    /// they queue too, so the order holds; from the first that cannot go, the
    /// rest wait. A refusal of the entry itself throws and nothing is kept.
    func submit(_ actions: [ClockifyPendingWrite.Action], workspaceID: String, userID: String,
                client: ClockifyClient) async throws -> Submitted {
        let writes = actions.map {
            ClockifyPendingWrite(action: $0, workspaceID: workspaceID, userID: userID, queuedAt: now())
        }
        var result = Submitted()

        guard waiting.isEmpty else {
            append(writes)
            _ = await flush(client: client)
            result.queued = writes.filter { write in all.contains { $0.id == write.id } }
            return result
        }

        for (index, write) in writes.enumerated() {
            do {
                if let created = try await perform(write, client: client.with(.write)) { result.created.append(created) }
            } catch where ClockifyError.isRetryable(error) {
                var rest = Array(writes[index...])
                rest[0].lastError = error.localizedDescription
                append(rest)
                result.queued = rest
                return result
            }
        }
        return result
    }

    /// Sends what waits, oldest first, until the hour runs out or Clockify
    /// fails. A write Clockify refuses is set aside and the next one tried.
    /// Does nothing while another process is sending.
    func flush(client: ClockifyClient) async -> FlushReport {
        var report = FlushReport()
        guard !waiting.isEmpty, let lock = ClockifyProcessLock(url: flushLockURL) else { return report }
        defer { withExtendedLifetime(lock) {} }

        // Read again under the lock: the other process may have sent some.
        for write in waiting {
            do {
                _ = try await perform(write, client: client.with(.write))
                remove(id: write.id)
                report.sent += 1
            } catch where ClockifyError.isRetryable(error) {
                note(write.id, error: error.localizedDescription, rejected: false)
                report.stoppedBy = error.localizedDescription
                return report
            } catch {
                note(write.id, error: error.localizedDescription, rejected: true)
                report.rejected += 1
            }
        }
        return report
    }

    private func perform(_ write: ClockifyPendingWrite, client: ClockifyClient) async throws -> ClockifyTimeEntry? {
        switch write.action {
        case .add(let entry):
            return try await client.addEntry(workspaceID: write.workspaceID, entry)
        case .stop(let end):
            return try await client.stopTimer(workspaceID: write.workspaceID, userID: write.userID, end: end)
        }
    }

    private func note(_ id: UUID, error: String, rejected: Bool) {
        file.update { writes in
            guard let index = writes.firstIndex(where: { $0.id == id }) else { return }
            writes[index].lastError = error
            writes[index].rejected = rejected
        }
    }
}
