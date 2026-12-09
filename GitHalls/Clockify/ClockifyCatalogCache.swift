//
//  ClockifyCatalogCache.swift
//  GitHalls
//

import CryptoKit
import Foundation

/// The answers that barely change — who the key belongs to, its workspaces,
/// projects, tags and the task of an issue — kept on disk. Without it every
/// launch, and every `githalls clockify` run, would spend five of the hour's
/// thirty requests asking the same thing.
final class ClockifyCatalogCache {
    struct Stored: Codable {
        var savedAt: Date
        var data: Data
    }

    /// The user and their workspaces: a week. Projects, tags, tasks: half a day.
    static let accountAge: TimeInterval = 7 * 86_400
    static let listAge: TimeInterval = 12 * 3600

    static func forKey(_ apiKey: String) -> ClockifyCatalogCache {
        ClockifyCatalogCache(apiKey: apiKey, file: sharedFile)
    }

    private static let sharedFile = ClockifyLockedFile<[String: Stored]>(
        url: ClockifyStore.directory.appending(path: "catalog.json"), empty: { [:] }
    )

    private let prefix: String
    private let file: ClockifyLockedFile<[String: Stored]>
    var now: () -> Date = { .now }

    /// The key is never written: entries are filed under a digest of it, so
    /// another key never reads this one's catalog.
    init(apiKey: String, file: ClockifyLockedFile<[String: Stored]>) {
        prefix = SHA256.hash(data: Data(apiKey.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() + "/"
        self.file = file
    }

    /// The cached answer when fresh enough, else `fetch`'s, which is kept.
    func value<Value: Codable>(_ name: String, maxAge: TimeInterval,
                               fetch: () async throws -> Value) async throws -> Value {
        if let cached: Value = cached(name, maxAge: maxAge) { return cached }
        let fresh = try await fetch()
        store(fresh, name)
        return fresh
    }

    func cached<Value: Codable>(_ name: String, maxAge: TimeInterval) -> Value? {
        guard let stored = file.read()[prefix + name], now().timeIntervalSince(stored.savedAt) < maxAge else { return nil }
        return try? JSONDecoder().decode(Value.self, from: stored.data)
    }

    func store<Value: Codable>(_ value: Value, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let now = now()
        file.update { $0[prefix + name] = Stored(savedAt: now, data: data) }
    }

    /// Everything this key had, for when the user asks for a fresh look.
    func clear() {
        let prefix = prefix
        file.update { contents in contents = contents.filter { !$0.key.hasPrefix(prefix) } }
    }
}

extension ClockifyClient {
    /// The user, through the cache.
    func cachedUser(_ cache: ClockifyCatalogCache) async throws -> ClockifyUser {
        try await cache.value("user", maxAge: ClockifyCatalogCache.accountAge) { try await user() }
    }

    func cachedWorkspaces(_ cache: ClockifyCatalogCache) async throws -> [ClockifyWorkspace] {
        try await cache.value("workspaces", maxAge: ClockifyCatalogCache.accountAge) { try await workspaces() }
    }

    func cachedProjects(workspaceID: String, _ cache: ClockifyCatalogCache) async throws -> [ClockifyProject] {
        try await cache.value("projects/\(workspaceID)", maxAge: ClockifyCatalogCache.listAge) {
            try await projects(workspaceID: workspaceID)
        }
    }

    func cachedTags(workspaceID: String, _ cache: ClockifyCatalogCache) async throws -> [ClockifyTag] {
        try await cache.value("tags/\(workspaceID)", maxAge: ClockifyCatalogCache.listAge) {
            try await tags(workspaceID: workspaceID)
        }
    }

    func cachedTasks(workspaceID: String, projectID: String, name: String?,
                     _ cache: ClockifyCatalogCache) async throws -> [ClockifyTask] {
        try await cache.value("tasks/\(workspaceID)/\(projectID)/\(name ?? "")", maxAge: ClockifyCatalogCache.listAge) {
            try await tasks(workspaceID: workspaceID, projectID: projectID, name: name)
        }
    }
}
