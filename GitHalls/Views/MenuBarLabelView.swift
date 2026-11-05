//
//  MenuBarLabelView.swift
//  GitHalls
//

import SwiftUI

struct MenuBarLabelView: View {
    let viewModel: RepositoryViewModel
    let clockify: ClockifyViewModel

    var body: some View {
        Group {
            if let running = clockify.running {
                // A timer left running is the thing to see from any app.
                Label {
                    Text(timerText(elapsed: max(clockify.menuBarNow, .now).timeIntervalSince(running.start)))
                } icon: {
                    Image(systemName: "timer")
                }
            } else {
                Label {
                    if viewModel.repositoryURL != nil {
                        Text(viewModel.currentBranch ?? "…")
                    }
                } icon: {
                    Image(systemName: iconName)
                }
            }
        }
        .onAppear { clockify.startWatchingRunning() }
    }

    private func timerText(elapsed: TimeInterval) -> String {
        let clock = ClockifyViewModel.shortClock(elapsed)
        guard viewModel.repositoryURL != nil, let branch = viewModel.currentBranch else { return clock }
        return "\(clock) · \(branch)"
    }

    private var iconName: String {
        guard viewModel.repositoryURL != nil else { return "arrow.triangle.branch" }
        if !viewModel.changes.isEmpty { return "circle.fill" }
        if viewModel.syncAhead > 0 { return "arrow.up.circle.fill" }
        if viewModel.syncBehind > 0 { return "arrow.down.circle.fill" }
        return "checkmark.circle"
    }
}
