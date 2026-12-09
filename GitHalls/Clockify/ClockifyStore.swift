//
//  ClockifyStore.swift
//  GitHalls
//

import Foundation

/// Where the Clockify bookkeeping lives: the hour's budget, the writes waiting
/// to go and the cached catalog. A folder of our own and not the App Group:
/// the `githalls clockify` command runs the same binary and must see the same
/// files, and the widget has no use for them.
enum ClockifyStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "GitHalls/Clockify", directoryHint: .isDirectory)
    }
}

/// A JSON file that the app and the command line both change. Every change is
/// read-modify-write under an exclusive `flock`, so two processes never undo
/// each other's work.
final class ClockifyLockedFile<Value: Codable> {
    let url: URL
    private let empty: () -> Value

    init(url: URL, empty: @escaping () -> Value) {
        self.url = url
        self.empty = empty
    }

    /// The current contents; a missing or unreadable file reads as empty.
    func read() -> Value {
        withLock { load() }
    }

    /// Changes the contents and answers whatever `body` does.
    @discardableResult
    func update<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        try withLock {
            var value = load()
            let result = try body(&value)
            save(value)
            return result
        }
    }

    private func load() -> Value {
        guard let data = try? Data(contentsOf: url),
              let value = try? Self.decoder.decode(Value.self, from: data)
        else { return empty() }
        return value
    }

    private func save(_ value: Value) {
        guard let data = try? Self.encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func withLock<Result>(_ body: () throws -> Result) rethrows -> Result {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(url.path + ".lock", O_CREAT | O_RDWR, 0o644)
        // No lock file (a read-only disk): carry on unlocked rather than lose the write.
        guard descriptor >= 0 else { return try body() }
        defer { close(descriptor) }

        flock(descriptor, LOCK_EX)
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    /// Dates as plain numbers: ISO 8601 would drop the fractions of a second,
    /// and a date read back must equal the one written.
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder { JSONDecoder() }
}

/// Held for as long as one process sends the queued writes, so the app and the
/// command line never send the same one twice. Not waited for: whoever finds it
/// taken leaves the sending to the other.
final class ClockifyProcessLock {
    private var descriptor: Int32 = -1

    init?(url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(url.path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        self.descriptor = descriptor
    }

    deinit {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}
