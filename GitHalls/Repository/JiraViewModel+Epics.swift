//
//  JiraViewModel+Epics.swift
//  GitHalls
//

import Foundation

/// What the epic menus need from one project: which types can join an epic,
/// and the open epics to join.
struct JiraProjectEpics: Equatable, Sendable {
    var types: [JiraIssueType]
    var epics: [JiraIssueRef]
}

/// Choosing a card's epic without going to Jira.
extension JiraViewModel {
    /// The project's epics, one request per project however many cards ask.
    func epics(forProject projectKey: String) async throws -> JiraProjectEpics {
        if let cached = epicsByProject[projectKey] { return cached }
        if let running = epicsTasks[projectKey] { return try await running.value }

        let client = try client()
        let task = Task<JiraProjectEpics, Error> {
            let types = try await client.issueTypes(projectKey: projectKey)
            return JiraProjectEpics(types: types, epics: try await client.openEpics(projectKey: projectKey, types: types))
        }
        epicsTasks[projectKey] = task
        do {
            let loaded = try await task.value
            // A refresh meanwhile cleared the cache; this answer is still good.
            epicsByProject[projectKey] = loaded
            epicsTasks[projectKey] = nil
            return loaded
        } catch {
            epicsTasks[projectKey] = nil
            throw error
        }
    }

    /// What a context menu can show without waiting, like the moves.
    func cachedEpics(for issue: JiraIssue) -> JiraProjectEpics? {
        epicsByProject[JiraIssueKey.project(of: issue.key)]
    }

    /// Warms `cachedEpics` while the pointer rests on a card. Quiet on failure.
    func prefetchEpics(for issue: JiraIssue) async {
        _ = try? await epics(forProject: JiraIssueKey.project(of: issue.key))
    }

    /// Whether this card can join an epic at all; true until the types are known.
    func canHaveEpic(_ issue: JiraIssue) -> Bool {
        JiraEpic.canHaveEpic(type: issue.type, among: cachedEpics(for: issue)?.types ?? [])
    }

    /// Puts the issue in `epic`, or takes it out with nil. The card shows the
    /// new epic at once and goes back if Jira refuses.
    @discardableResult
    func setEpic(_ issue: JiraIssue, _ epic: JiraIssueRef?) async -> Bool {
        let confirmation = epic.map { "\(issue.key) added to \($0.summary)." } ?? "\(issue.key) removed from its epic."
        return await optimistic(issue, confirmation: confirmation, patch: { current in
            var patched = current
            patched.parentKey = epic?.key
            patched.parentSummary = epic?.summary
            patched.parentIsEpic = epic == nil ? nil : true
            return patched
        }, perform: { client in
            try await client.setParent(key: issue.key, parentKey: epic?.key)
        })
    }
}
