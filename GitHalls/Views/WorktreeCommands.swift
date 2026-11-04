//
//  WorktreeCommands.swift
//  GitHalls
//

import SwiftUI

/// A "Worktree" menu: step through the branches checked out side by side, or
/// jump straight to one with ⌃⌘1…9.
struct WorktreeCommands: Commands {
    let viewModel: RepositoryViewModel

    var body: some Commands {
        CommandMenu("Worktree") {
            Button("Next Worktree") { viewModel.openAdjacentWorktree(1) }
                .keyboardShortcut("]", modifiers: [.control, .command])
                .disabled(!viewModel.hasMultipleWorktrees)
            Button("Previous Worktree") { viewModel.openAdjacentWorktree(-1) }
                .keyboardShortcut("[", modifiers: [.control, .command])
                .disabled(!viewModel.hasMultipleWorktrees)

            let list = viewModel.openableWorktrees
            if list.count > 1 {
                Divider()
                ForEach(Array(list.enumerated()), id: \.element.id) { index, worktree in
                    let isCurrent = viewModel.currentWorktree?.id == worktree.id
                    let button = Button {
                        viewModel.openWorktree(worktree)
                    } label: {
                        if isCurrent {
                            Label(worktree.displayName, systemImage: "checkmark")
                        } else {
                            Text(worktree.displayName)
                        }
                    }
                    if index < 9 {
                        button.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.control, .command])
                    } else {
                        button
                    }
                }
            }

            Divider()
            Button("Refresh Worktrees") { Task { await viewModel.loadWorktrees() } }
                .disabled(viewModel.repositoryURL == nil)
        }
    }
}
