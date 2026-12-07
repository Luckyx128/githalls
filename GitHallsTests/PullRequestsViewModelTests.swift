//
//  PullRequestsViewModelTests.swift
//  GitHallsTests
//

import Foundation
import Testing
@testable import GitHalls

@MainActor
struct PullRequestsViewModelTests {
    private typealias PullRequest = PullRequestsWidgetSnapshot.PullRequest

    private func pr(_ number: Int, _ repository: String, title: String = "Something", author: String? = nil,
                    head: String? = nil, minutesAgo: Double = 0) -> PullRequest {
        PullRequest(url: "https://github.com/o/\(repository)/pull/\(number)", number: number, title: title,
                    repository: repository, author: author, isDraft: false, review: .required, checks: nil,
                    updatedAt: Date(timeIntervalSince1970: 1_000_000 - minutesAgo * 60), headBranch: head)
    }

    private func model() -> PullRequestsViewModel {
        let model = PullRequestsViewModel()
        model.setSnapshotForTesting(PullRequestsWidgetSnapshot(
            isAvailable: true,
            toReview: [pr(212, "sigraweb2.0", author: "murilo", minutesAgo: 1), pr(44, "WS-MTRGO-2.0", minutesAgo: 5)],
            mine: [pr(44, "WS-MTRGO-2.0", minutesAgo: 5), pr(9, "pdv", head: "feature-SWEB-7700", minutesAgo: 3)],
            toReviewCount: 2, mineCount: 2, updatedAt: .now
        ))
        return model
    }

    @Test func listsWhatTheSidebarPicked() {
        let model = model()
        #expect(model.shown.map(\.number) == [212, 44])
        model.selection = .list(.mine)
        #expect(model.shown.map(\.number) == [44, 9])
    }

    @Test func aRepositoryShowsBothListsOnceNewestFirst() {
        let model = model()
        #expect(model.repositories.map(\.name) == ["pdv", "sigraweb2.0", "WS-MTRGO-2.0"])
        #expect(model.repositories.map(\.count) == [1, 1, 1])
        model.selection = .repository("WS-MTRGO-2.0")
        #expect(model.shown.map(\.number) == [44])
    }

    @Test func theFilterReadsTitleRepositoryAuthorAndBranch() {
        let model = model()
        model.selection = .list(.mine)
        model.filterText = "SWEB-7700"
        #expect(model.shown.map(\.number) == [9])
        model.selection = .list(.toReview)
        model.filterText = "muri"
        #expect(model.shown.map(\.number) == [212])
        model.filterText = "#44"
        #expect(model.shown.map(\.number) == [44])
    }

    @Test func knowsAReviewRequestFromItsOwn() {
        let model = model()
        #expect(model.isReviewRequest(pr(212, "sigraweb2.0")))
        #expect(!model.isReviewRequest(pr(9, "pdv")))
    }
}
