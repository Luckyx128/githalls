//
//  JiraEpic.swift
//  GitHalls
//

import Foundation

/// Epics: telling one apart from other parents, and finding the open ones a
/// card can join.
enum JiraEpic {
    /// Names an epic type goes by when Jira leaves out `hierarchyLevel`.
    private static let names: Set<String> = ["epic", "épico", "epico"]

    /// Level 1 is the epic level, whatever the site calls it; the name is the
    /// fallback for answers without a level.
    static func isEpic(issueType raw: [String: Any]?) -> Bool {
        guard let raw else { return false }
        if let level = raw["hierarchyLevel"] as? Int { return level == 1 }
        return (raw["name"] as? String).map { names.contains($0.lowercased()) } ?? false
    }

    /// Only a story-level issue joins an epic: a subtask follows its parent,
    /// and an epic cannot sit inside another.
    static func canHaveEpic(type: String, among types: [JiraIssueType]) -> Bool {
        guard let match = types.first(where: { $0.name == type }) else {
            return !names.contains(type.lowercased())
        }
        return match.hierarchyLevel == 0 && !match.isSubtask
    }

    /// Open epics of the project, newest first. Type ids rather than "Epic",
    /// which a translated site calls something else.
    static func openEpicsJQL(projectKey: String, epicTypeIDs: [String]) -> String {
        let project = projectKey.replacingOccurrences(of: "\"", with: "\\\"")
        let types = epicTypeIDs.joined(separator: ", ")
        return "project = \"\(project)\" AND issuetype in (\(types)) AND statusCategory != Done ORDER BY created DESC"
    }
}

extension JiraClient {
    /// The project's open epics. None when the project has no epic type.
    func openEpics(projectKey: String, types: [JiraIssueType], limit: Int = 200) async throws -> [JiraIssueRef] {
        let ids = types.filter { $0.hierarchyLevel == 1 }.map(\.id)
        guard !ids.isEmpty else { return [] }

        return try await search(jql: JiraEpic.openEpicsJQL(projectKey: projectKey, epicTypeIDs: ids), limit: limit)
            .map { JiraIssueRef(key: $0.key, summary: $0.summary, status: $0.status,
                                statusCategory: $0.statusCategory, type: $0.type) }
    }
}
