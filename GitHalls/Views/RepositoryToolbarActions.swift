//
//  RepositoryToolbarActions.swift
//  GitHalls
//

import SwiftUI

/// The toolbar buttons that give way to the "⋯" menu as the window narrows.
/// Listed in the order they show; the last ones are the first to fold away.
enum RepositoryToolbarAction: CaseIterable, Identifiable {
    case merge, pullRequest, editor, terminal, finder, refresh

    var id: Self { self }

    var title: String {
        switch self {
        case .merge: "Merge…"
        case .pullRequest: "Create Pull Request…"
        case .editor: "Open in Editor"
        case .terminal: "Open in Terminal"
        case .finder: "Reveal in Finder"
        case .refresh: "Refresh"
        }
    }

    var systemImage: String {
        switch self {
        case .merge: "arrow.triangle.merge"
        case .pullRequest: "arrow.triangle.pull"
        case .editor: "chevron.left.forwardslash.chevron.right"
        case .terminal: "terminal"
        case .finder: "folder"
        case .refresh: "arrow.clockwise"
        }
    }

    var help: String {
        switch self {
        case .merge: "Merge a branch into this one"
        case .pullRequest: "Create a pull request from this branch (⌘R)"
        case .editor: "Open the repository in your editor"
        case .terminal: "Open a terminal in the repository"
        case .finder: "Show the repository in Finder"
        case .refresh: "Reload the changed files"
        }
    }

    var shortcut: KeyboardShortcut? {
        self == .pullRequest ? KeyboardShortcut("r", modifiers: .command) : nil
    }

    /// Width of one icon button in the toolbar, its share of the spacing included.
    static let slotWidth: CGFloat = 38

    /// How many actions fit in `width`, counted from the first.
    static func visibleCount(in width: CGFloat) -> Int {
        guard width > 0 else { return 0 }
        return min(allCases.count, Int(width / slotWidth))
    }
}
