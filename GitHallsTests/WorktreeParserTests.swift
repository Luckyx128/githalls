//
//  WorktreeParserTests.swift
//  GitHallsTests
//

import Foundation
import Testing
@testable import GitHalls

struct WorktreeParserTests {
    @Test func readsTheMainCheckoutAndEachLinkedWorktree() {
        let raw = """
        worktree /Users/me/app
        HEAD 7939d00bc1752bbfb36fc685f50bad412888a39b
        branch refs/heads/main

        worktree /Users/me/.maestri/floors/app--feat-x
        HEAD 3fea04ccb90d17dae945078026fd7ed4722c482f
        branch refs/heads/feat/x

        worktree /Users/me/.maestri/floors/app--detached
        HEAD 1111111aaaaaaa
        detached
        locked reason here

        worktree /Users/me/gone
        HEAD 2222222bbbbbbb
        branch refs/heads/old
        prunable gitdir file points to non-existent location

        """
        let worktrees = WorktreeParser.parse(raw)

        #expect(worktrees.map(\.url.path) == [
            "/Users/me/app",
            "/Users/me/.maestri/floors/app--feat-x",
            "/Users/me/.maestri/floors/app--detached",
            "/Users/me/gone",
        ])
        #expect(worktrees.map(\.isMain) == [true, false, false, false])
        #expect(worktrees.map(\.branch) == ["main", "feat/x", nil, "old"])
        #expect(worktrees[2].displayName == "1111111")
        #expect(worktrees[2].isLocked)
        #expect(!worktrees[3].isOpenable)
        #expect(worktrees.filter(\.isOpenable).count == 3)
    }

    @Test func aBareMainIsListedButNotOpenable() {
        let raw = """
        worktree /srv/app.git
        bare

        worktree /srv/app-main
        HEAD abc
        branch refs/heads/main
        """
        let worktrees = WorktreeParser.parse(raw)
        #expect(worktrees.count == 2)
        #expect(worktrees[0].isBare)
        #expect(!worktrees[0].isOpenable)
        #expect(worktrees[1].isOpenable)
    }

    @Test func countsChangedPathsAndReadsAheadBehind() {
        let raw = """
        # branch.oid 3fea04ccb90d17dae945078026fd7ed4722c482f
        # branch.head feat/x
        # branch.upstream origin/feat/x
        # branch.ab +2 -1
        1 .M N... 100644 100644 100644 aaa bbb lib/a.dart
        1 M. N... 100644 100644 100644 aaa bbb lib/b.dart
        ? new.txt
        """
        let summary = WorktreeParser.summary(fromStatusV2: raw)
        #expect(summary == WorktreeSummary(changedFiles: 3, ahead: 2, behind: 1))
    }

    @Test func aBranchWithoutUpstreamHasNoCounts() {
        let raw = """
        # branch.oid 3fea04ccb90d17dae945078026fd7ed4722c482f
        # branch.head feat/x
        """
        let summary = WorktreeParser.summary(fromStatusV2: raw)
        #expect(summary == WorktreeSummary(changedFiles: 0, ahead: nil, behind: nil))
    }

    @Test func theSameFolderMatchesThroughASymlink() throws {
        // The temporary folder lives under /var, which is a link to /private/var.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let resolved = URL(fileURLWithPath: "/private" + folder.resolvingSymlinksInPath().path)

        let worktree = Worktree(url: resolved, head: nil, branch: "main",
                                isMain: true, isBare: false, isLocked: false, isPrunable: false)
        #expect(worktree.isSameFolder(as: folder))
        #expect(!worktree.isSameFolder(as: folder.deletingLastPathComponent()))
    }
}
