//
//  RepositoryCommands.swift
//  GitHalls
//

import SwiftUI

/// File menu: add repositories and jump between them from the keyboard.
struct RepositoryCommands: Commands {
    let viewModel: RepositoryViewModel

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Add Repository…") { viewModel.pickRepository() }
                .keyboardShortcut("o", modifiers: .command)
            Button("Switch Repository…") { viewModel.isShowingRepositorySwitcher = true }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
    }
}
