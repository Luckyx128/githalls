//
//  PullRequestsWidget.swift
//  GitHallsWidget
//

import SwiftUI
import WidgetKit

struct PullRequestsEntry: TimelineEntry {
    let date: Date
    let snapshot: PullRequestsWidgetSnapshot?
}

struct PullRequestsProvider: TimelineProvider {
    func placeholder(in context: Context) -> PullRequestsEntry {
        PullRequestsEntry(date: .now, snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (PullRequestsEntry) -> Void) {
        let stored = WidgetSnapshotStore.read(PullRequestsWidgetSnapshot.self, from: WidgetSnapshotStore.pullRequestsFile)
        completion(PullRequestsEntry(date: .now, snapshot: stored ?? (context.isPreview ? .preview : nil)))
    }

    /// The app asks GitHub every few minutes and reloads when the answer changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<PullRequestsEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.read(PullRequestsWidgetSnapshot.self, from: WidgetSnapshotStore.pullRequestsFile)
        completion(Timeline(entries: [PullRequestsEntry(date: .now, snapshot: snapshot)], policy: .never))
    }
}

struct PullRequestsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.pullRequests, provider: PullRequestsProvider()) { entry in
            PullRequestsWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Pull Requests")
        .description("Pull requests waiting for your review, and yours with their review and checks.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Where a pull request sits in the widget: someone wants your review, or it is yours.
enum PullRequestRole {
    case toReview, mine
}

struct PullRequestsWidgetView: View {
    typealias PullRequest = PullRequestsWidgetSnapshot.PullRequest

    let entry: PullRequestsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            if !snapshot.isAvailable {
                OpenGitHallsHint(systemImage: "arrow.triangle.pull", text: "Log in to the GitHub CLI: gh auth login")
            } else if family == .systemSmall {
                counts(snapshot)
                    .widgetURL(WidgetLink.showPullRequests(snapshot.toReviewCount > 0 ? .toReview : .mine))
            } else if snapshot.toReview.isEmpty && snapshot.mine.isEmpty {
                VStack(alignment: .leading) {
                    header(snapshot)
                    OpenGitHallsHint(systemImage: "checkmark.circle", text: "No open pull requests")
                }
                .widgetURL(WidgetLink.showPullRequests())
            } else {
                // A row opens its pull request on GitHub; anywhere else, the
                // whole list in GitHalls.
                list(snapshot)
                    .widgetURL(WidgetLink.showPullRequests(snapshot.toReview.isEmpty ? .mine : .toReview))
            }
        } else {
            OpenGitHallsHint(systemImage: "arrow.triangle.pull", text: "Open GitHalls to show your pull requests")
        }
    }

    // MARK: Small

    private func counts(_ snapshot: PullRequestsWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title
            Spacer(minLength: 0)
            count(snapshot.toReviewCount, "to review", systemImage: "eye.fill", tint: .blue)
            count(snapshot.mineCount, "yours open", systemImage: "arrow.triangle.pull", tint: .secondary)
            if let first = snapshot.mine.first(where: { $0.checks == .failure }) {
                Label("\(first.repository) #\(first.number)", systemImage: "xmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func count(_ value: Int, _ label: LocalizedStringKey, systemImage: String, tint: some ShapeStyle) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .widgetAccentable()
            Text("\(value)")
                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Medium and large

    private var rowLimit: Int { family == .systemLarge ? 7 : 3 }

    /// Review requests first: someone is waiting on them. The large widget
    /// gives each list its own heading; the medium one has no room for that.
    private func rows(_ snapshot: PullRequestsWidgetSnapshot) -> (toReview: [PullRequest], mine: [PullRequest]) {
        let review = Array(snapshot.toReview.prefix(family == .systemLarge ? 4 : rowLimit))
        let mine = Array(snapshot.mine.prefix(rowLimit - review.count))
        // A short review list leaves its room to the other.
        return (review, mine)
    }

    private func list(_ snapshot: PullRequestsWidgetSnapshot) -> some View {
        let (review, mine) = rows(snapshot)
        let sectioned = family == .systemLarge
        return VStack(alignment: .leading, spacing: 0) {
            header(snapshot)
                .padding(.bottom, 4)
            if sectioned && !review.isEmpty {
                sectionTitle("Review requested", count: snapshot.toReviewCount, url: WidgetLink.showPullRequests(.toReview))
            }
            ForEach(review) { pullRequest in
                row(pullRequest, role: .toReview)
            }
            if sectioned && !mine.isEmpty {
                sectionTitle("Yours", count: snapshot.mineCount, url: WidgetLink.showPullRequests(.mine))
                    .padding(.top, review.isEmpty ? 0 : 6)
            }
            ForEach(mine) { pullRequest in
                row(pullRequest, role: .mine)
            }
            Spacer(minLength: 0)
        }
    }

    private var title: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.pull")
                .widgetAccentable()
            Text("Pull Requests")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
    }

    private func header(_ snapshot: PullRequestsWidgetSnapshot) -> some View {
        HStack(spacing: 10) {
            title
            Spacer(minLength: 4)
            if family != .systemLarge {
                Label("\(snapshot.toReviewCount)", systemImage: "eye.fill")
                    .foregroundStyle(snapshot.toReviewCount > 0 ? AnyShapeStyle(.blue) : AnyShapeStyle(.secondary))
                Label("\(snapshot.mineCount)", systemImage: "person.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .labelStyle(CompactLabelStyle())
        .font(.caption.monospacedDigit())
    }

    private func sectionTitle(_ text: LocalizedStringKey, count: Int, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 4) {
                Text(text)
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .font(.caption2.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func row(_ pullRequest: PullRequest, role: PullRequestRole) -> some View {
        if let url = URL(string: pullRequest.url) {
            Link(destination: url) {
                PullRequestRow(pullRequest: pullRequest, role: role)
            }
            .frame(maxHeight: 40)
        }
    }
}

/// A pull request on one line: what state it is in, its title, where it is,
/// and how its checks went.
struct PullRequestRow: View {
    let pullRequest: PullRequestsWidgetSnapshot.PullRequest
    let role: PullRequestRole

    var body: some View {
        HStack(spacing: 8) {
            stateIcon
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(pullRequest.title)
                    .font(.callout)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            checksIcon
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    /// "WS-MTRGO-2.0 #44 · ana" for a review request; yours go without the author.
    private var subtitle: String {
        let place = "\(pullRequest.repository) #\(pullRequest.number)"
        guard role == .toReview, let author = pullRequest.author else { return place }
        return "\(place) · \(author)"
    }

    @ViewBuilder
    private var stateIcon: some View {
        switch (role, pullRequest.isDraft, pullRequest.review) {
        case (.toReview, _, _):
            Image(systemName: "eye.fill").foregroundStyle(.blue)
        case (.mine, true, _):
            Image(systemName: "pencil.circle").foregroundStyle(.secondary)
        case (.mine, false, .approved):
            Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
        case (.mine, false, .changesRequested):
            Image(systemName: "exclamationmark.bubble.fill").foregroundStyle(.orange)
        case (.mine, false, .required):
            Image(systemName: "clock").foregroundStyle(.secondary)
        case (.mine, false, .none):
            Image(systemName: "arrow.triangle.pull").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var checksIcon: some View {
        switch pullRequest.checks {
        case .success:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failure:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .pending:
            Image(systemName: "circle.dashed").foregroundStyle(.orange)
        case nil:
            EmptyView()
        }
    }
}

extension PullRequestsWidgetSnapshot {
    static let preview: PullRequestsWidgetSnapshot = {
        func pr(_ number: Int, _ title: String, _ repo: String, author: String? = nil, draft: Bool = false,
                review: PullRequest.Review = .required, checks: PullRequest.Checks? = .success) -> PullRequest {
            PullRequest(url: "https://github.com/Ambiensys/\(repo)/pull/\(number)", number: number, title: title,
                        repository: repo, author: author, isDraft: draft, review: review, checks: checks, updatedAt: .now)
        }
        return PullRequestsWidgetSnapshot(
            isAvailable: true,
            toReview: [
                pr(212, "SWEB-7810 ajusta filtro de MTR por período", "sigraweb2.0", author: "murilo", checks: .pending),
                pr(88, "Corrige timeout na emissão de CDF", "WS-SIGRA2.0", author: "ana")
            ],
            mine: [
                pr(44, "fix-SWEB-7617", "WS-MTRGO-2.0"),
                pr(215, "SWEB-7827 front da ordem de serviço", "sigraweb2.0", review: .changesRequested, checks: .failure),
                pr(31, "feat: desktop widgets", "GitHalls", review: .approved),
                pr(9, "wip: etiquetas", "pdv-sistema", draft: true, checks: nil)
            ],
            toReviewCount: 2, mineCount: 4, updatedAt: .now
        )
    }()
}

#Preview(as: .systemSmall) {
    PullRequestsWidget()
} timeline: {
    PullRequestsEntry(date: .now, snapshot: .preview)
}

#Preview(as: .systemMedium) {
    PullRequestsWidget()
} timeline: {
    PullRequestsEntry(date: .now, snapshot: .preview)
}

#Preview(as: .systemLarge) {
    PullRequestsWidget()
} timeline: {
    PullRequestsEntry(date: .now, snapshot: .preview)
}
