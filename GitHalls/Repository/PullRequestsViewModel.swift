//
//  PullRequestsViewModel.swift
//  GitHalls
//

import Foundation
import Observation

/// The open pull requests that concern the user, on every repository and every
/// `gh` account: the ones waiting on their review and their own. One fetch
/// feeds both the Pull Requests section and the desktop widget.
@Observable
@MainActor
final class PullRequestsViewModel {
    typealias PullRequest = PullRequestsWidgetSnapshot.PullRequest

    /// What the sidebar picked: one of the two lists, or one repository's
    /// pull requests from both.
    enum Selection: Hashable {
        case list(WidgetLink.PullRequestList)
        case repository(String)
    }

    private let github = GitHubService()

    /// Nil until the first answer.
    private(set) var snapshot: PullRequestsWidgetSnapshot?
    private(set) var isLoading = false
    /// When the last answer came; nil before one has.
    private(set) var refreshedAt: Date?
    /// gh is logged in but GitHub did not answer: offline, rate limited.
    private(set) var failed = false

    var selection: Selection = .list(.toReview)
    var filterText = ""

    private var refreshTask: Task<Void, Never>?

    /// Asks GitHub again. Callers that arrive while a request is out wait for
    /// that one instead of starting a second.
    func refresh() async {
        if let refreshTask { return await refreshTask.value }
        let task = Task { await load() }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let found = await github.pullRequestDashboard() {
            snapshot = found
            failed = false
            refreshedAt = .now
        } else if await github.hasAccounts() {
            // Keep what is on screen.
            failed = true
        } else {
            snapshot = PullRequestsWidgetSnapshot(
                isAvailable: false, toReview: [], mine: [], toReviewCount: 0, mineCount: 0, updatedAt: .now
            )
            failed = false
            refreshedAt = .now
        }
    }

    /// Tests hand in an answer instead of asking GitHub.
    func setSnapshotForTesting(_ snapshot: PullRequestsWidgetSnapshot) {
        self.snapshot = snapshot
    }

    // MARK: - What the section shows

    var isAvailable: Bool { snapshot?.isAvailable ?? true }

    /// Each repository with an open pull request of either list, by name.
    var repositories: [(name: String, count: Int)] {
        guard let snapshot else { return [] }
        var counts: [String: Int] = [:]
        for pullRequest in Self.unique(snapshot.toReview + snapshot.mine) {
            counts[pullRequest.repository, default: 0] += 1
        }
        return counts.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { (name: $0.key, count: $0.value) }
    }

    /// The selected list, narrowed by the filter text.
    var shown: [PullRequest] {
        guard let snapshot else { return [] }
        let list: [PullRequest]
        switch selection {
        case .list(.toReview): list = snapshot.toReview
        case .list(.mine): list = snapshot.mine
        case .repository(let name):
            list = Self.unique(snapshot.toReview + snapshot.mine)
                .filter { $0.repository == name }
                .sorted { $0.updatedAt > $1.updatedAt }
        }
        return list.filter { Self.matches($0, filterText) }
    }

    /// Whether the user is asked to review it, as opposed to having opened it.
    func isReviewRequest(_ pullRequest: PullRequest) -> Bool {
        snapshot?.toReview.contains { $0.url == pullRequest.url } ?? false
    }

    nonisolated static func matches(_ pullRequest: PullRequest, _ filter: String) -> Bool {
        let text = filter.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        return [pullRequest.title, pullRequest.repository, "#\(pullRequest.number)",
                pullRequest.author ?? "", pullRequest.headBranch ?? ""]
            .contains { $0.localizedCaseInsensitiveContains(text) }
    }

    /// A pull request of the user's that also asks for their review is listed once.
    nonisolated static func unique(_ pullRequests: [PullRequest]) -> [PullRequest] {
        var seen = Set<String>()
        return pullRequests.filter { seen.insert($0.url).inserted }
    }
}
