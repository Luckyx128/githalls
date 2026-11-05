//
//  SavedRepositoriesStoreTests.swift
//  GitHallsTests
//

import Testing
import Foundation
@testable import GitHalls

struct SavedRepositoriesStoreTests {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "SavedRepositoriesStoreTests-\(UUID().uuidString)")!
    }

    @Test func keepsEveryRepositoryWithoutACap() {
        let defaults = makeDefaults()
        for index in 0..<40 {
            SavedRepositoriesStore.addOrPromote(URL(fileURLWithPath: "/repos/r\(index)"), defaults: defaults)
        }
        let saved = SavedRepositoriesStore.load(defaults: defaults)
        #expect(saved.count == 40)
        #expect(saved.first?.path == "/repos/r39")
        #expect(saved.last?.path == "/repos/r0")
    }

    @Test func reopeningMovesARepositoryToTheTopWithoutADuplicate() {
        let defaults = makeDefaults()
        SavedRepositoriesStore.addOrPromote(URL(fileURLWithPath: "/repos/a"), defaults: defaults)
        SavedRepositoriesStore.addOrPromote(URL(fileURLWithPath: "/repos/b"), defaults: defaults)
        SavedRepositoriesStore.addOrPromote(URL(fileURLWithPath: "/repos/a/"), defaults: defaults)
        #expect(SavedRepositoriesStore.load(defaults: defaults).map(\.path) == ["/repos/a", "/repos/b"])
    }

    @Test func removeTakesOnlyThatRepositoryOut() {
        let defaults = makeDefaults()
        SavedRepositoriesStore.addOrPromote(URL(fileURLWithPath: "/repos/a"), defaults: defaults)
        SavedRepositoriesStore.addOrPromote(URL(fileURLWithPath: "/repos/b"), defaults: defaults)
        SavedRepositoriesStore.remove(URL(fileURLWithPath: "/repos/a"), defaults: defaults)
        #expect(SavedRepositoriesStore.load(defaults: defaults).map(\.path) == ["/repos/b"])
    }
}
