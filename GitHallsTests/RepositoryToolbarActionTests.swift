//
//  RepositoryToolbarActionTests.swift
//  GitHallsTests
//

import Testing
import CoreGraphics
@testable import GitHalls

struct RepositoryToolbarActionTests {
    @Test func actionsFoldAwayFromTheEndAsRoomShrinks() {
        let slot = RepositoryToolbarAction.slotWidth
        #expect(RepositoryToolbarAction.visibleCount(in: -50) == 0)
        #expect(RepositoryToolbarAction.visibleCount(in: slot * 2.5) == 2)
        #expect(RepositoryToolbarAction.visibleCount(in: 10_000) == RepositoryToolbarAction.allCases.count)
    }
}
