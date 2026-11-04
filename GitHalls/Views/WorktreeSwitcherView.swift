//
//  WorktreeSwitcherView.swift
//  GitHalls
//

import SwiftUI

/// Every branch checked out at once (one per worktree, as Maestri floors are),
/// and how much work each one holds. Picking one shows it in this window.
struct WorktreeSwitcherView: View {
    @Bindable var viewModel: RepositoryViewModel
    var onOpen: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Worktrees")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            List {
                ForEach(viewModel.worktrees) { worktree in
                    row(worktree)
                }
            }
            .frame(minHeight: 120, maxHeight: 360)

            Divider()

            Text("⌃⌘] next · ⌃⌘[ previous")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .frame(width: 380)
        .task {
            await viewModel.loadWorktrees()
        }
    }

    private func isCurrent(_ worktree: Worktree) -> Bool {
        viewModel.currentWorktree?.id == worktree.id
    }

    @ViewBuilder
    private func row(_ worktree: Worktree) -> some View {
        Button {
            viewModel.openWorktree(worktree)
            onOpen()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: worktree.isMain ? "house" : "arrow.triangle.branch")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(worktree.displayName)
                            .fontWeight(isCurrent(worktree) ? .semibold : .regular)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if worktree.branch == nil {
                            Text("detached")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if worktree.isLocked {
                            Image(systemName: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help("Locked worktree")
                        }
                    }
                    Text(worktree.isPrunable ? "Folder is gone" : Self.displayPath(worktree.url))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                Spacer(minLength: 8)

                if let summary = viewModel.worktreeSummaries[worktree.id] {
                    SummaryBadges(summary: summary)
                }

                Image(systemName: "checkmark")
                    .foregroundStyle(.secondary)
                    .opacity(isCurrent(worktree) ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(worktree.url.path)
        .contextMenu {
            Button("Reveal in Finder") { QuickActions.revealInFinder(worktree.url) }
            Button("Open in Terminal") { QuickActions.openInTerminal(worktree.url) }
            Button("Open in Editor") { Task { await QuickActions.openInEditor(worktree.url) } }
            Divider()
            Button("Copy Path") { QuickActions.copyToClipboard(worktree.url.path) }
            if let branch = worktree.branch {
                Button("Copy Branch Name") { QuickActions.copyToClipboard(branch) }
            }
        }
        .disabled(!worktree.isOpenable)
    }

    /// `~/.maestri/floors/app--feat-x` rather than the full home path.
    static func displayPath(_ url: URL) -> String {
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }
}

/// Changed files and push/pull counts, only the ones that are not zero.
private struct SummaryBadges: View {
    let summary: WorktreeSummary

    var body: some View {
        HStack(spacing: 6) {
            if summary.changedFiles > 0 {
                Label("\(summary.changedFiles)", systemImage: "pencil")
                    .foregroundStyle(.orange)
                    .help("\(summary.changedFiles) changed file\(summary.changedFiles == 1 ? "" : "s")")
            }
            if let ahead = summary.ahead, ahead > 0 {
                Text("↑\(ahead)")
                    .help("\(ahead) commit\(ahead == 1 ? "" : "s") to push")
            }
            if let behind = summary.behind, behind > 0 {
                Text("↓\(behind)")
                    .help("\(behind) commit\(behind == 1 ? "" : "s") to pull")
            }
            if summary.changedFiles == 0, (summary.ahead ?? 0) == 0, (summary.behind ?? 0) == 0 {
                Text("clean")
                    .foregroundStyle(.tertiary)
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.system(.caption, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
}
