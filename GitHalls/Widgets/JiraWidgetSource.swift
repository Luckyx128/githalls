//
//  JiraWidgetSource.swift
//  GitHalls
//

import Foundation

/// What the Jira widget shows: the user's issues in the sprint running now,
/// or, outside any sprint, the open ones assigned to them.
enum JiraWidgetSource {
    /// Mine in an active sprint. `openSprints()` alone also takes the planned ones.
    static let sprintJQL =
        "assignee = currentUser() AND sprint in openSprints() AND sprint not in futureSprints() ORDER BY Rank ASC"

    /// A team on kanban, or between sprints.
    static let assignedJQL = "assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC"

    /// The large widget shows eight; a few more cost nothing.
    static let issueLimit = 12

    /// A sprint holds a few dozen at most; the search stops well past that.
    static let searchLimit = 100

    static func category(_ raw: String) -> JiraWidgetSnapshot.Issue.Category {
        switch raw {
        case "done": .done
        case "new": .toDo
        default: .inProgress
        }
    }

    /// What is left goes on the widget, in progress first and otherwise in the
    /// order Jira gave (the board's rank, for the sprint); the done ones only
    /// count. Without a sprint there is nothing to count against.
    static func snapshot(issues: [JiraIssue], sprint: JiraSprint?, site: URL, now: Date) -> JiraWidgetSnapshot {
        let mapped = issues.map { issue in
            JiraWidgetSnapshot.Issue(
                key: issue.key,
                summary: issue.summary,
                status: issue.status,
                category: category(issue.statusCategory),
                type: issue.type,
                url: site.appendingPathComponent("browse").appendingPathComponent(issue.key).absoluteString
            )
        }
        let inProgress = mapped.filter { $0.category == .inProgress }
        let toDo = mapped.filter { $0.category == .toDo }
        let open = inProgress + toDo
        let done = mapped.count { $0.category == .done }
        return JiraWidgetSnapshot(
            isConnected: true,
            sprint: sprint.map { JiraWidgetSnapshot.Sprint(name: $0.name, endDate: $0.endDate) },
            issues: Array(open.prefix(issueLimit)),
            doneCount: sprint == nil ? 0 : done,
            totalCount: sprint == nil ? open.count : mapped.count,
            homeURL: site.appendingPathComponent("jira/your-work").absoluteString,
            updatedAt: now
        )
    }

    /// The sprint the issues run in, when the issue could not say: the one
    /// active sprint of its project. Two teams sharing a project each run one,
    /// and then it is a guess not worth showing.
    static func onlyActive(_ sprints: [JiraSprint]) -> JiraSprint? {
        let active = sprints.filter { $0.state == .active }
        return active.count == 1 ? active[0] : nil
    }
}

extension JiraClient {
    /// The active sprint an issue is in. The Agile API answers the sprint
    /// field by name, which the v3 one only knows by a per-site custom id.
    func activeSprint(ofIssue key: String) async throws -> JiraSprint? {
        let escaped = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
        let object = try await send(request(path: "/rest/agile/1.0/issue/\(escaped)?fields=sprint")) as? [String: Any]
        let fields = object?["fields"] as? [String: Any]
        return (fields?["sprint"] as? [String: Any]).flatMap(JiraSprint.init(json:))
    }
}
