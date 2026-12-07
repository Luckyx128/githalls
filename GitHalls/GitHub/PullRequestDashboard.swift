//
//  PullRequestDashboard.swift
//  GitHalls
//

import Foundation

/// The open pull requests that concern the user, across repositories: one
/// GraphQL search per `gh` account for the ones waiting on their review and
/// the ones they opened.
nonisolated enum PullRequestDashboard {
    typealias PullRequest = PullRequestsWidgetSnapshot.PullRequest

    /// What one account found.
    struct Page: Equatable {
        var toReview: [PullRequest]
        var mine: [PullRequest]
        var toReviewCount: Int
        var mineCount: Int
    }

    /// The app lists them all; GitHub's search stops at a hundred a page.
    static let pageSize = 50

    /// Both searches in one request. `review-requested` counts requests made
    /// to a team the user is on, as GitHub's own "Review requests" tab does.
    static let query = """
    query {
      mine: search(query: "is:pr is:open author:@me archived:false sort:updated-desc", type: ISSUE, first: \(pageSize)) { issueCount nodes { ...pr } }
      review: search(query: "is:pr is:open review-requested:@me archived:false sort:updated-desc", type: ISSUE, first: \(pageSize)) { issueCount nodes { ...pr } }
    }
    fragment pr on PullRequest {
      number title url isDraft updatedAt
      headRefName baseRefName additions deletions
      repository { name owner { login } }
      author { login }
      reviewDecision
      commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    }
    """

    static func page(fromJSON data: Data) -> Page? {
        guard let response = try? decoder.decode(Response.self, from: data) else { return nil }
        let searches = response.data
        return Page(
            toReview: searches.review.nodes.compactMap { $0?.pullRequest },
            mine: searches.mine.nodes.compactMap { $0?.pullRequest },
            toReviewCount: searches.review.issueCount,
            mineCount: searches.mine.issueCount
        )
    }

    /// One snapshot from every account's page. A pull request two accounts
    /// can see is listed and counted once.
    static func merge(_ pages: [Page], now: Date = .now) -> PullRequestsWidgetSnapshot {
        func combine(_ lists: [[PullRequest]], total: Int) -> ([PullRequest], Int) {
            var seen = Set<String>()
            var merged: [PullRequest] = []
            var duplicates = 0
            for pullRequest in lists.joined() {
                if seen.insert(pullRequest.url).inserted {
                    merged.append(pullRequest)
                } else {
                    duplicates += 1
                }
            }
            merged.sort { $0.updatedAt > $1.updatedAt }
            return (Array(merged.prefix(pageSize)), max(merged.count, total - duplicates))
        }
        let review = combine(pages.map(\.toReview), total: pages.map(\.toReviewCount).reduce(0, +))
        let mine = combine(pages.map(\.mine), total: pages.map(\.mineCount).reduce(0, +))
        return PullRequestsWidgetSnapshot(
            isAvailable: true,
            toReview: review.0, mine: mine.0,
            toReviewCount: review.1, mineCount: mine.1,
            updatedAt: now
        )
    }

    // MARK: - Response

    private struct Response: Decodable {
        struct Searches: Decodable {
            let mine: Search
            let review: Search
        }

        struct Search: Decodable {
            let issueCount: Int
            let nodes: [Node?]
        }

        /// Every field optional: a search of type ISSUE answers `{}` for
        /// anything that is not a pull request.
        struct Node: Decodable {
            struct Repository: Decodable {
                struct Owner: Decodable { let login: String }
                let name: String
                let owner: Owner?
            }
            struct Author: Decodable { let login: String }
            struct Commits: Decodable {
                struct Item: Decodable {
                    struct Commit: Decodable {
                        struct Rollup: Decodable { let state: String }
                        let statusCheckRollup: Rollup?
                    }
                    let commit: Commit
                }
                let nodes: [Item?]
            }

            let number: Int?
            let title: String?
            let url: String?
            let isDraft: Bool?
            let updatedAt: Date?
            let repository: Repository?
            let author: Author?
            let reviewDecision: String?
            let commits: Commits?
            let headRefName: String?
            let baseRefName: String?
            let additions: Int?
            let deletions: Int?

            var pullRequest: PullRequest? {
                guard let number, let title, let url, let repository else { return nil }
                let rollup = commits?.nodes.last??.commit.statusCheckRollup?.state
                return PullRequest(
                    url: url, number: number, title: title,
                    repository: repository.name, author: author?.login,
                    isDraft: isDraft ?? false,
                    review: PullRequestDashboard.review(reviewDecision),
                    checks: PullRequestDashboard.checks(rollup),
                    updatedAt: updatedAt ?? .distantPast,
                    owner: repository.owner?.login,
                    headBranch: headRefName,
                    baseBranch: baseRefName,
                    additions: additions,
                    deletions: deletions
                )
            }
        }

        let data: Searches
    }

    static func review(_ decision: String?) -> PullRequest.Review {
        switch decision {
        case "APPROVED": .approved
        case "CHANGES_REQUESTED": .changesRequested
        case "REVIEW_REQUIRED": .required
        default: .none
        }
    }

    /// GitHub's rollup states folded into three.
    static func checks(_ state: String?) -> PullRequest.Checks? {
        switch state {
        case "SUCCESS": .success
        case "FAILURE", "ERROR": .failure
        case "PENDING", "EXPECTED": .pending
        default: nil
        }
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
