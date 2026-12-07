//
//  RepositoriesWidget.swift
//  GitHallsWidget
//

import SwiftUI
import WidgetKit

struct RepositoriesEntry: TimelineEntry {
    let date: Date
    let snapshot: RepositoriesWidgetSnapshot?
}

struct RepositoriesProvider: TimelineProvider {
    func placeholder(in context: Context) -> RepositoriesEntry {
        RepositoriesEntry(date: .now, snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (RepositoriesEntry) -> Void) {
        let stored = WidgetSnapshotStore.read(RepositoriesWidgetSnapshot.self, from: WidgetSnapshotStore.repositoriesFile)
        completion(RepositoriesEntry(date: .now, snapshot: stored ?? (context.isPreview ? .preview : nil)))
    }

    /// The app reloads whenever a repository's status changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<RepositoriesEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.read(RepositoriesWidgetSnapshot.self, from: WidgetSnapshotStore.repositoriesFile)
        completion(Timeline(entries: [RepositoriesEntry(date: .now, snapshot: snapshot)], policy: .never))
    }
}

struct RepositoriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.repositories, provider: RepositoriesProvider()) { entry in
            RepositoriesWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Repositories")
        .description("Branch, changes and sync of the repositories you opened last.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct RepositoriesWidgetView: View {
    let entry: RepositoriesEntry
    @Environment(\.widgetFamily) private var family

    private var rowLimit: Int {
        switch family {
        case .systemLarge: 6
        case .systemMedium: 3
        default: 1
        }
    }

    var body: some View {
        if let repositories = entry.snapshot?.repositories, let first = repositories.first {
            if family == .systemSmall {
                SingleRepositoryView(repository: first)
                    .widgetURL(WidgetLink.openRepository(first.path))
            } else {
                list(Array(repositories.prefix(rowLimit)))
            }
        } else if entry.snapshot != nil {
            OpenGitHallsHint(systemImage: "folder", text: "Open a repository in GitHalls")
        } else {
            OpenGitHallsHint(systemImage: "arrow.triangle.branch", text: "Open GitHalls to show your repositories")
        }
    }

    private func list(_ repositories: [RepositoriesWidgetSnapshot.Repository]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch")
                    .widgetAccentable()
                Text("Repositories")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.bottom, 6)

            ForEach(Array(repositories.enumerated()), id: \.element.id) { index, repository in
                if index > 0 {
                    Divider()
                }
                Link(destination: WidgetLink.openRepository(repository.path)) {
                    RepositoryRow(repository: repository)
                }
                .frame(maxHeight: .infinity)
            }
            if repositories.count < rowLimit {
                Spacer(minLength: 0)
            }
        }
    }
}

/// One repository on a line: name and branch, then what is pending.
struct RepositoryRow: View {
    let repository: RepositoriesWidgetSnapshot.Repository

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(repository.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    if repository.isOpen {
                        Image(systemName: "macwindow")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("Open in GitHalls")
                    }
                }
                Text(repository.branch ?? String(localized: "detached HEAD"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            RepositoryBadges(repository: repository)
        }
        .contentShape(Rectangle())
    }
}

struct RepositoryBadges: View {
    let repository: RepositoriesWidgetSnapshot.Repository

    var body: some View {
        HStack(spacing: 6) {
            if repository.isClean {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .widgetAccentable()
            } else {
                if repository.changedFiles > 0 {
                    Label("\(repository.changedFiles)", systemImage: "circle.fill")
                        .foregroundStyle(.orange)
                }
                if let ahead = repository.ahead, ahead > 0 {
                    Label("\(ahead)", systemImage: "arrow.up")
                        .foregroundStyle(.blue)
                }
                if let behind = repository.behind, behind > 0 {
                    Label("\(behind)", systemImage: "arrow.down")
                        .foregroundStyle(.purple)
                }
            }
        }
        .labelStyle(CompactLabelStyle())
        .font(.caption.monospacedDigit())
    }
}

/// Icon and number close together, the icon smaller.
struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// The small widget: one repository, with room to spell out its state.
struct SingleRepositoryView: View {
    let repository: RepositoriesWidgetSnapshot.Repository

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(repository.name)
                .font(.headline)
                .lineLimit(1)
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch")
                    .widgetAccentable()
                Text(repository.branch ?? String(localized: "detached HEAD"))
                    .lineLimit(2)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if repository.isClean {
                Label("Up to date", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    if repository.changedFiles > 0 {
                        Label(repository.changedFiles == 1 ? "1 change" : "\(repository.changedFiles) changes",
                              systemImage: "circle.fill")
                            .foregroundStyle(.orange)
                    }
                    if let ahead = repository.ahead, ahead > 0 {
                        Label("\(ahead) to push", systemImage: "arrow.up")
                            .foregroundStyle(.blue)
                    }
                    if let behind = repository.behind, behind > 0 {
                        Label("\(behind) to pull", systemImage: "arrow.down")
                            .foregroundStyle(.purple)
                    }
                }
                .font(.caption)
                .labelStyle(CompactLabelStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension RepositoriesWidgetSnapshot {
    static let preview = RepositoriesWidgetSnapshot(
        repositories: [
            Repository(path: "/p/GitHalls", name: "GitHalls", branch: "feat/desktop-widgets",
                       changedFiles: 4, ahead: 2, behind: 0, isOpen: true),
            Repository(path: "/p/sigraweb2.0", name: "sigraweb2.0", branch: "SWEB-6851-melhoria-pdf",
                       changedFiles: 0, ahead: 0, behind: 3, isOpen: false),
            Repository(path: "/p/WS-Sigra", name: "WS-Sigra", branch: "main",
                       changedFiles: 0, ahead: 0, behind: 0, isOpen: false),
            Repository(path: "/p/dotfiles", name: "dotfiles", branch: "main",
                       changedFiles: 1, ahead: nil, behind: nil, isOpen: false)
        ],
        updatedAt: .now
    )
}

#Preview(as: .systemSmall) {
    RepositoriesWidget()
} timeline: {
    RepositoriesEntry(date: .now, snapshot: .preview)
}

#Preview(as: .systemMedium) {
    RepositoriesWidget()
} timeline: {
    RepositoriesEntry(date: .now, snapshot: .preview)
}

#Preview(as: .systemLarge) {
    RepositoriesWidget()
} timeline: {
    RepositoriesEntry(date: .now, snapshot: .preview)
}
