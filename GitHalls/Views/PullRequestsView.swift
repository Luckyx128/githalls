//
//  PullRequestsView.swift
//  GitHalls
//

import AppKit
import SwiftUI

/// Which pull requests the section lists: the two lists, and below them each
/// repository that has any.
struct PullRequestsSidebarView: View {
    @Bindable var viewModel: PullRequestsViewModel

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.isAvailable {
                list
                Divider()
                footer
            } else {
                ContentUnavailableView {
                    Label("GitHub CLI Not Logged In", systemImage: "arrow.triangle.pull")
                } description: {
                    Text("Run gh auth login in a terminal, then refresh.")
                } actions: {
                    Button("Refresh") { Task { await viewModel.refresh() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var list: some View {
        List(selection: $viewModel.selection) {
            Section("Pull Requests") {
                Label("Review Requested", systemImage: "eye")
                    .badge(viewModel.snapshot?.toReviewCount ?? 0)
                    .tag(PullRequestsViewModel.Selection.list(.toReview))
                Label("Yours", systemImage: "person")
                    .badge(viewModel.snapshot?.mineCount ?? 0)
                    .tag(PullRequestsViewModel.Selection.list(.mine))
            }
            if !viewModel.repositories.isEmpty {
                Section("Repositories") {
                    ForEach(viewModel.repositories, id: \.name) { repository in
                        Label(repository.name, systemImage: "folder")
                            .lineLimit(1)
                            .badge(repository.count)
                            .tag(PullRequestsViewModel.Selection.repository(repository.name))
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Group {
                if viewModel.isLoading {
                    Text("Updating…")
                } else if viewModel.failed {
                    Label("GitHub did not answer", systemImage: "exclamationmark.triangle")
                } else if let refreshedAt = viewModel.refreshedAt {
                    Text("Updated \(refreshedAt, format: .relative(presentation: .named))")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                Task { await viewModel.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isLoading)
            .help("Refresh")
        }
        .padding(8)
    }
}

/// The pull requests of what the sidebar picked, newest first. A click opens
/// one on GitHub.
struct PullRequestsListView: View {
    typealias PullRequest = PullRequestsWidgetSnapshot.PullRequest

    @Bindable var viewModel: PullRequestsViewModel
    let repository: RepositoryViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .task {
            // The widget's sweep runs every few minutes; opening the list is
            // when the user wants it now.
            if viewModel.refreshedAt.map({ Date.now.timeIntervalSince($0) > 30 }) ?? true {
                await viewModel.refresh()
            }
        }
    }

    private var title: String {
        switch viewModel.selection {
        case .list(.toReview): String(localized: "Review Requested")
        case .list(.mine): String(localized: "Your Pull Requests")
        case .repository(let name): name
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
            Text("\(viewModel.shown.count)")
                .font(.title3.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            TextField("Filter", text: $viewModel.filterText, prompt: Text("Filter by title, repository, author or branch"))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        let shown = viewModel.shown
        if viewModel.snapshot == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if shown.isEmpty {
            ContentUnavailableView(
                viewModel.filterText.isEmpty ? "No Open Pull Requests" : "No Matches",
                systemImage: viewModel.filterText.isEmpty ? "checkmark.circle" : "magnifyingglass",
                description: Text(emptyDescription)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(shown) { pullRequest in
                PullRequestListRow(
                    pullRequest: pullRequest,
                    isReviewRequest: viewModel.isReviewRequest(pullRequest),
                    localRepository: localRepository(for: pullRequest),
                    onOpenRepository: { open($0) }
                )
            }
            .listStyle(.inset)
        }
    }

    private var emptyDescription: String {
        guard viewModel.filterText.isEmpty else { return String(localized: "Nothing here matches the filter.") }
        return switch viewModel.selection {
        case .list(.toReview): String(localized: "Nobody is waiting on your review.")
        case .list(.mine): String(localized: "You have no open pull requests.")
        case .repository: String(localized: "This repository has no open pull requests for you.")
        }
    }

    /// A saved repository whose folder has the pull request's repository name.
    private func localRepository(for pullRequest: PullRequest) -> URL? {
        repository.savedRepositoryURLs.first {
            $0.lastPathComponent.caseInsensitiveCompare(pullRequest.repository) == .orderedSame
        }
    }

    private func open(_ url: URL) {
        repository.open(url)
        repository.sidebarMode = .changes
    }
}

/// One pull request: its state, title, where it goes, and how review and
/// checks stand.
struct PullRequestListRow: View {
    let pullRequest: PullRequestsWidgetSnapshot.PullRequest
    let isReviewRequest: Bool
    let localRepository: URL?
    let onOpenRepository: (URL) -> Void

    private var url: URL? { URL(string: pullRequest.url) }

    var body: some View {
        Button {
            if let url { NSWorkspace.shared.open(url) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                stateIcon
                    .font(.title3)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(pullRequest.title)
                        .font(.rowPrimary)
                        .lineLimit(2)
                    Text(place)
                        .font(.rowSecondary)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let branches {
                        Text(branches)
                            .font(.rowMono)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 6) {
                        reviewBadge
                        checksIcon
                    }
                    if let additions = pullRequest.additions, let deletions = pullRequest.deletions {
                        DiffLineCountBadges(added: additions, removed: deletions)
                    }
                    Text(pullRequest.updatedAt, format: .relative(presentation: .named))
                        .font(.rowSecondary)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(pullRequest.url)
        .contextMenu { menu }
    }

    /// "Ambiensys/WS-MTRGO-2.0 #44 · lucas"
    private var place: String {
        let repository = pullRequest.owner.map { "\($0)/\(pullRequest.repository)" } ?? pullRequest.repository
        var text = "\(repository) #\(pullRequest.number)"
        if let author = pullRequest.author { text += " · \(author)" }
        return text
    }

    /// "homologacao ← fix-SWEB-7617", the way GitHub draws it.
    private var branches: String? {
        guard let head = pullRequest.headBranch else { return nil }
        guard let base = pullRequest.baseBranch else { return head }
        return "\(base) ← \(head)"
    }

    @ViewBuilder
    private var menu: some View {
        if let url {
            Button("Open on GitHub") { NSWorkspace.shared.open(url) }
            Button("Copy Link") { copy(url.absoluteString) }
        }
        if let head = pullRequest.headBranch {
            Button("Copy Branch Name") { copy(head) }
        }
        if let localRepository {
            Divider()
            Button("Open \(localRepository.lastPathComponent) in GitHalls") { onOpenRepository(localRepository) }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @ViewBuilder
    private var stateIcon: some View {
        if isReviewRequest {
            Image(systemName: "eye.fill").foregroundStyle(.blue)
        } else if pullRequest.isDraft {
            Image(systemName: "pencil.circle").foregroundStyle(.secondary)
        } else {
            Image(systemName: "arrow.triangle.pull").foregroundStyle(.green)
        }
    }

    @ViewBuilder
    private var reviewBadge: some View {
        if pullRequest.isDraft {
            badge("Draft", .secondary)
        } else {
            switch pullRequest.review {
            case .approved: badge("Approved", .green)
            case .changesRequested: badge("Changes requested", .orange)
            case .required: badge("Review required", .secondary)
            case .none: EmptyView()
            }
        }
    }

    private func badge(_ text: LocalizedStringKey, _ color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    private var checksIcon: some View {
        switch pullRequest.checks {
        case .success:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Checks passed")
        case .failure:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).help("Checks failed")
        case .pending:
            Image(systemName: "circle.dashed").foregroundStyle(.orange).help("Checks running")
        case nil:
            EmptyView()
        }
    }
}
