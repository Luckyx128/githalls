//
//  PullRequestDashboardTests.swift
//  GitHallsTests
//

import Foundation
import Testing
@testable import GitHalls

struct PullRequestDashboardTests {
    private let json = """
    {"data":{
      "mine":{"issueCount":2,"nodes":[
        {"number":44,"title":"fix-SWEB-7617","url":"https://github.com/Ambiensys/WS-MTRGO-2.0/pull/44","isDraft":false,
         "updatedAt":"2026-12-05T18:20:00Z","repository":{"name":"WS-MTRGO-2.0"},"author":{"login":"lucasAmbiensys"},
         "reviewDecision":"REVIEW_REQUIRED","commits":{"nodes":[{"commit":{"statusCheckRollup":null}}]}},
        {"number":9,"title":"wip","url":"https://github.com/Luckyx128/pdv/pull/9","isDraft":true,
         "updatedAt":"2026-12-06T10:00:00Z","repository":{"name":"pdv"},"author":{"login":"Luckyx128"},
         "reviewDecision":null,"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"ERROR"}}}]}}
      ]},
      "review":{"issueCount":1,"nodes":[
        {"number":212,"title":"SWEB-7810","url":"https://github.com/Ambiensys/sigraweb2.0/pull/212","isDraft":false,
         "updatedAt":"2026-12-07T09:00:00Z","repository":{"name":"sigraweb2.0"},"author":null,
         "reviewDecision":"CHANGES_REQUESTED","commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"PENDING"}}}]}},
        {}
      ]}
    }}
    """

    @Test func readsBothSearches() throws {
        let page = try #require(PullRequestDashboard.page(fromJSON: Data(json.utf8)))
        #expect(page.mineCount == 2)
        #expect(page.toReviewCount == 1)

        let first = page.mine[0]
        #expect(first.number == 44)
        #expect(first.repository == "WS-MTRGO-2.0")
        #expect(first.review == .required)
        #expect(first.checks == nil)
        #expect(!first.isDraft)

        #expect(page.mine[1].isDraft)
        #expect(page.mine[1].review == PullRequestsWidgetSnapshot.PullRequest.Review.none)
        #expect(page.mine[1].checks == .failure)

        // The empty node is something other than a pull request.
        #expect(page.toReview.count == 1)
        #expect(page.toReview[0].author == nil)
        #expect(page.toReview[0].review == .changesRequested)
        #expect(page.toReview[0].checks == .pending)
    }

    @Test func aBrokenAnswerIsNoPage() {
        #expect(PullRequestDashboard.page(fromJSON: Data("{\"errors\":[]}".utf8)) == nil)
    }

    @Test func mergesAccountsNewestFirstAndCountsSharedOnesOnce() throws {
        let page = try #require(PullRequestDashboard.page(fromJSON: Data(json.utf8)))
        var other = PullRequestDashboard.Page(toReview: [], mine: [], toReviewCount: 0, mineCount: 1)
        other.mine = [page.mine[0]]   // the same PR, seen from the other account

        let snapshot = PullRequestDashboard.merge([page, other])
        #expect(snapshot.mine.map(\.number) == [9, 44])
        #expect(snapshot.mineCount == 2)
        #expect(snapshot.toReviewCount == 1)
        #expect(snapshot.isAvailable)
    }

    @Test func countsBeyondTheListStay() {
        let pr = PullRequestsWidgetSnapshot.PullRequest(
            url: "u", number: 1, title: "t", repository: "r", author: nil,
            isDraft: false, review: .none, checks: nil, updatedAt: .now
        )
        let page = PullRequestDashboard.Page(toReview: [pr], mine: [], toReviewCount: 35, mineCount: 0)
        #expect(PullRequestDashboard.merge([page]).toReviewCount == 35)
    }
}
