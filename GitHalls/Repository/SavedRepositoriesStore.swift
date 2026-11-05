//
//  SavedRepositoriesStore.swift
//  GitHalls
//
//  Created by Lucas de Amorim on 28/08/26.
//

import Foundation

/// Every repository you have opened, most recently opened first. There is no
/// cap: a repository leaves the list only when you remove it.
enum SavedRepositoriesStore {
    /// The key of the old ten-item recents list, so those carry over.
    private static let key = "recentRepositoryPaths"

    static func load(defaults: UserDefaults = .standard) -> [URL] {
        paths(defaults).map { URL(fileURLWithPath: $0) }
    }

    /// Adds `url` to the list, or moves it to the top if it is already there.
    static func addOrPromote(_ url: URL, defaults: UserDefaults = .standard) {
        var paths = paths(defaults)
        paths.removeAll { isSameFolder($0, url) }
        paths.insert(url.standardizedFileURL.path, at: 0)
        defaults.set(paths, forKey: key)
    }

    static func remove(_ url: URL, defaults: UserDefaults = .standard) {
        var paths = paths(defaults)
        paths.removeAll { isSameFolder($0, url) }
        defaults.set(paths, forKey: key)
    }

    private static func paths(_ defaults: UserDefaults) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    /// `/a/b` and `/a/b/` are one folder.
    private static func isSameFolder(_ path: String, _ url: URL) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path == url.standardizedFileURL.path
    }
}
