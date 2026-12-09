//
//  JiraEpicTests.swift
//  GitHallsTests
//

import Testing
import Foundation
@testable import GitHalls

struct JiraEpicTests {
    private func decode(_ json: String) throws -> JiraIssue {
        let raw = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        return try #require(JiraClient.issue(from: raw))
    }

    @Test func epicParentIsReadAsTheEpic() throws {
        let issue = try decode("""
        {"key":"APP-2","fields":{"summary":"S","parent":{"key":"APP-1",
         "fields":{"summary":"Checkout","issuetype":{"name":"Épico","hierarchyLevel":1}}}}}
        """)

        #expect(issue.epic?.key == "APP-1")
        #expect(issue.epic?.summary == "Checkout")
    }

    @Test func storyParentOfASubtaskIsNoEpic() throws {
        let issue = try decode("""
        {"key":"APP-3","fields":{"summary":"S","parent":{"key":"APP-2",
         "fields":{"summary":"Story","issuetype":{"name":"Story","hierarchyLevel":0}}}}}
        """)

        #expect(issue.parentKey == "APP-2")
        #expect(issue.epic == nil)
    }

    @Test func epicNameIsTheFallbackWithoutALevel() {
        #expect(JiraEpic.isEpic(issueType: ["name": "Epic"]))
        #expect(JiraEpic.isEpic(issueType: ["name": "épico"]))
        #expect(!JiraEpic.isEpic(issueType: ["name": "Task"]))
        #expect(!JiraEpic.isEpic(issueType: nil))
    }

    @Test func onlyStoryLevelTypesJoinAnEpic() {
        let types = [
            JiraIssueType(id: "1", name: "Tarefa", hierarchyLevel: 0),
            JiraIssueType(id: "2", name: "Subtarefa", isSubtask: true, hierarchyLevel: -1),
            JiraIssueType(id: "3", name: "Épico", hierarchyLevel: 1)
        ]

        #expect(JiraEpic.canHaveEpic(type: "Tarefa", among: types))
        #expect(!JiraEpic.canHaveEpic(type: "Subtarefa", among: types))
        #expect(!JiraEpic.canHaveEpic(type: "Épico", among: types))
        #expect(!JiraEpic.canHaveEpic(type: "Epic", among: []))
        #expect(JiraEpic.canHaveEpic(type: "Bug", among: []))
    }

    @Test func filterMatchesTheEpicTitle() {
        var issue = JiraIssue(key: "APP-2", summary: "Fix button", status: "x", statusCategory: "new",
                              type: "Task", priority: nil, updated: Date())
        issue.parentKey = "APP-1"
        issue.parentSummary = "Checkout"
        issue.parentIsEpic = true

        #expect(issue.matches("checkout"))
        issue.parentIsEpic = false
        #expect(!issue.matches("checkout"))
    }

    @Test func openEpicsSearchesByEpicTypeIDs() async throws {
        let mock = MockJira { _ in
            MockReply(json: #"{"isLast":true,"issues":[{"key":"APP-1","fields":{"summary":"Checkout","status":{"name":"Doing","statusCategory":{"key":"indeterminate"}},"issuetype":{"name":"Epic"}}}]}"#)
        }
        let types = [JiraIssueType(id: "10", name: "Task"), JiraIssueType(id: "11", name: "Epic", hierarchyLevel: 1)]

        let epics = try await mock.client.openEpics(projectKey: "APP", types: types)

        #expect(epics.map(\.key) == ["APP-1"])
        #expect(epics.first?.summary == "Checkout")
        let jql = try #require(mock.requests.first?.json?["jql"] as? String)
        #expect(jql.contains("project = \"APP\""))
        #expect(jql.contains("issuetype in (11)"))
        #expect(jql.contains("statusCategory != Done"))
    }

    @Test func projectWithoutEpicTypeAsksNothing() async throws {
        let mock = MockJira { _ in MockReply(status: 500) }

        let epics = try await mock.client.openEpics(projectKey: "APP", types: [JiraIssueType(id: "10", name: "Task")])

        #expect(epics.isEmpty)
        #expect(mock.requests.isEmpty)
    }

    @Test func issueWithEpicSurvivesCodable() throws {
        var issue = JiraIssue(key: "A-1", summary: "s", status: "x", statusCategory: "new", type: "t", priority: nil, updated: Date())
        issue.parentKey = "A-0"
        issue.parentSummary = "E"
        issue.parentIsEpic = true

        let decoded = try JSONDecoder().decode(JiraIssue.self, from: JSONEncoder().encode(issue))
        #expect(decoded.epic?.key == "A-0")
    }
}

@MainActor
struct JiraViewModelEpicTests {
    private func issue() -> JiraIssue {
        JiraIssue(key: "APP-2", summary: "Card", status: "To Do", statusCategory: "new",
                  type: "Task", priority: nil, updated: Date(timeIntervalSince1970: 0))
    }

    private func model(_ mock: MockJira) -> JiraViewModel {
        let viewModel = JiraViewModel()
        let client = mock.client
        viewModel.clientFactory = { client }
        viewModel.groups = JiraIssueGrouping.byStatus([issue()])
        return viewModel
    }

    @Test func settingAnEpicShowsItOnTheCard() async {
        let mock = MockJira { _ in MockReply(status: 204) }
        let viewModel = model(mock)

        let ok = await viewModel.setEpic(issue(), JiraIssueRef(key: "APP-1", summary: "Checkout"))

        #expect(ok)
        #expect(viewModel.boardIssue(for: "APP-2")?.epic?.summary == "Checkout")
        #expect((mock.requests.first?.fields?["parent"] as? [String: String]) == ["key": "APP-1"])
    }

    @Test func refusedEpicPutsTheCardBack() async {
        let mock = MockJira { _ in MockReply(status: 400, json: #"{"errorMessages":["Nope"]}"#) }
        let viewModel = model(mock)

        let ok = await viewModel.setEpic(issue(), JiraIssueRef(key: "APP-1", summary: "Checkout"))

        #expect(!ok)
        #expect(viewModel.boardIssue(for: "APP-2")?.epic == nil)
        #expect(viewModel.actionFailed)
    }

    @Test func epicsAreAskedOncePerProject() async throws {
        let mock = MockJira { sent in
            sent.path.contains("createmeta")
                ? MockReply(json: #"{"issueTypes":[{"id":"11","name":"Epic","hierarchyLevel":1}]}"#)
                : MockReply(json: #"{"isLast":true,"issues":[{"key":"APP-1","fields":{"summary":"Checkout"}}]}"#)
        }
        let viewModel = model(mock)

        await viewModel.prefetchEpics(for: issue())
        await viewModel.prefetchEpics(for: issue())

        #expect(viewModel.cachedEpics(for: issue())?.epics.map(\.key) == ["APP-1"])
        #expect(mock.requests.count == 2)
    }
}
