//
//  Worktree.swift
//  GitHalls
//

import Foundation

/// One checkout of the repository, as `git worktree list` sees it. Tools like
/// Maestri give each parallel task its own worktree, so several branches are
/// checked out at once, each in its own folder.
nonisolated struct Worktree: Identifiable, Hashable {
    let url: URL
    let head: String?
    /// Short name (`feat/x`), nil when HEAD is detached.
    let branch: String?
    /// The repository's own checkout: the first entry git lists.
    let isMain: Bool
    let isBare: Bool
    let isLocked: Bool
    /// Its folder is gone; git keeps the entry until `git worktree prune`.
    let isPrunable: Bool

    var id: String { url.path }

    /// What the list calls it: the branch, or the short hash when detached.
    var displayName: String {
        if let branch { return branch }
        if let head { return String(head.prefix(7)) }
        return url.lastPathComponent
    }

    /// Whether it can be opened in the window at all.
    var isOpenable: Bool { !isBare && !isPrunable }

    /// The same folder however it was reached (`/tmp` and `/private/tmp`).
    static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    func isSameFolder(as url: URL) -> Bool {
        Self.canonicalPath(self.url) == Self.canonicalPath(url)
    }
}

/// How busy a worktree is, so the list can say where work is waiting.
nonisolated struct WorktreeSummary: Hashable {
    var changedFiles: Int
    /// Nil when the branch has no upstream.
    var ahead: Int?
    var behind: Int?
}

nonisolated enum WorktreeParser {
    /// Parses `git worktree list --porcelain`: one block per worktree, blocks
    /// separated by a blank line, each line `key [value]`.
    static func parse(_ raw: String) -> [Worktree] {
        var worktrees: [Worktree] = []
        let blocks = raw.components(separatedBy: "\n\n")
        for block in blocks {
            var path: String?
            var head: String?
            var branch: String?
            var isBare = false
            var isLocked = false
            var isPrunable = false
            for line in block.split(separator: "\n", omittingEmptySubsequences: true) {
                let (key, value) = split(line)
                switch key {
                case "worktree": path = value
                case "HEAD": head = value
                case "branch": branch = value.map(shortBranchName)
                case "bare": isBare = true
                case "locked": isLocked = true
                case "prunable": isPrunable = true
                default: break
                }
            }
            guard let path, !path.isEmpty else { continue }
            worktrees.append(Worktree(
                url: URL(fileURLWithPath: path, isDirectory: true),
                head: head,
                branch: branch,
                isMain: worktrees.isEmpty,
                isBare: isBare,
                isLocked: isLocked,
                isPrunable: isPrunable
            ))
        }
        return worktrees
    }

    /// Reads `git status --porcelain=v2 --branch`: every line that is not a
    /// `#` header is one changed path.
    static func summary(fromStatusV2 raw: String) -> WorktreeSummary {
        var changed = 0
        var ahead: Int?
        var behind: Int?
        for line in raw.split(separator: "\n") {
            if line.hasPrefix("# branch.ab ") {
                let parts = line.dropFirst("# branch.ab ".count).split(separator: " ")
                if parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]) {
                    ahead = a
                    behind = abs(b)
                }
            } else if !line.hasPrefix("#") {
                changed += 1
            }
        }
        return WorktreeSummary(changedFiles: changed, ahead: ahead, behind: behind)
    }

    /// The branch from `# branch.head`; nil for a detached HEAD.
    static func branchHead(fromStatusV2 raw: String) -> String? {
        for line in raw.split(separator: "\n") where line.hasPrefix("# branch.head ") {
            let name = String(line.dropFirst("# branch.head ".count))
            return name == "(detached)" ? nil : name
        }
        return nil
    }

    private static func split(_ line: Substring) -> (String, String?) {
        guard let space = line.firstIndex(of: " ") else { return (String(line), nil) }
        return (String(line[..<space]), String(line[line.index(after: space)...]))
    }

    private static func shortBranchName(_ ref: String) -> String {
        ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
    }
}
