//
//  GitHallsWidgetBundle.swift
//  GitHallsWidget
//

import SwiftUI
import WidgetKit

@main
struct GitHallsWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClockifyWidget()
        RepositoriesWidget()
        PullRequestsWidget()
        JiraWidget()
    }
}

/// Shown when the app never wrote a snapshot, or could not reach the group.
struct OpenGitHallsHint: View {
    let systemImage: String
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
