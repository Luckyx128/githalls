//
//  JiraClient.swift
//  GitHalls
//

import Foundation

/// The Jira Cloud calls this app makes: who am I, which issues match a JQL
/// query, everything about one issue, which moves an issue can make, and the
/// two writes — move it, assign it. Nothing here caches or retries — the view
/// model decides when to ask, and a rate limit comes back as an error the user
/// can read.
struct JiraClient {
    let credentials: JiraCredentials

    /// Tests hand in a session wired to a mock `URLProtocol`.
    var session: URLSession = .shared

    /// How many times a 429 is waited out and retried before it is reported.
    var maxRetries = 2

    /// The longest `Retry-After` worth waiting for; a longer one is the user's to see.
    var maxRetryWait: TimeInterval = 30

    /// Replaced in tests so a retry does not cost real seconds.
    var retrySleep: @Sendable (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(for: .seconds(seconds))
    }

    /// Jira's cap per search page.
    static let searchPageSize = 100

    private static let searchPath = "/rest/api/3/search/jql"
    static let issuePath = "/rest/api/3/issue/"

    /// Only what a card renders; asking for everything costs Jira time it
    /// doesn't need to spend.
    /// `parent` so the card can show its epic.
    private static let cardFields = ["summary", "status", "issuetype", "priority", "updated", "assignee", "parent"]

    /// What the issue window shows on top of the card.
    private static let detailFields = [
        "summary", "status", "issuetype", "priority", "updated", "created",
        "assignee", "reporter", "labels", "description", "duedate", "components", "parent",
        "subtasks", "issuelinks"
    ]

    func myself() async throws -> (accountID: String, displayName: String) {
        let json = try await send(request(path: "/rest/api/3/myself"))
        guard let object = json as? [String: Any],
              let accountID = object["accountId"] as? String
        else { throw JiraError.malformedResponse }
        return (accountID, object["displayName"] as? String ?? credentials.email)
    }

    /// Up to `limit` issues, following the page cursor as far as it takes.
    func search(jql: String, limit: Int = 50) async throws -> [JiraIssue] {
        guard limit > 0 else { return [] }

        var issues: [JiraIssue] = []
        var token: String?

        for _ in 0..<Self.maxPages {
            let page = try await searchPage(jql: jql, limit: min(limit - issues.count, Self.searchPageSize), pageToken: token)
            issues += page.items
            token = page.nextPageToken
            if token == nil || issues.count >= limit { break }
        }
        return issues
    }

    /// One page of a JQL search; hand `nextPageToken` back for the next.
    func searchPage(jql: String, limit: Int = 50, pageToken: String? = nil) async throws -> JiraPage<JiraIssue> {
        var request = request(path: Self.searchPath, method: "POST")
        var body: [String: Any] = [
            "jql": jql,
            "fields": Self.cardFields,
            "maxResults": max(1, min(limit, Self.searchPageSize))
        ]
        if let pageToken { body["nextPageToken"] = pageToken }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let json = try await send(request)
        guard let object = json as? [String: Any],
              let issues = object["issues"] as? [[String: Any]]
        else { throw JiraError.malformedResponse }

        // `isLast` can be missing on older answers; no token is the same thing.
        let next = object["isLast"] as? Bool == true ? nil : object["nextPageToken"] as? String
        return JiraPage(items: issues.compactMap { Self.issue(from: $0) }, nextStart: nil, nextPageToken: next)
    }

    /// One issue with its description and people, for the detail window.
    func issue(key: String) async throws -> JiraIssue {
        let escaped = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
        let path = Self.issuePath + escaped + "?fields=" + Self.detailFields.joined(separator: ",")

        let json = try await send(request(path: path))
        guard let object = json as? [String: Any], let issue = Self.issue(from: object) else {
            throw JiraError.malformedResponse
        }
        return issue
    }

    // MARK: - Workflow

    /// The moves this issue can make right now. Transition names are the
    /// project's own invention; the target status and its category are the part
    /// that means the same thing in every project.
    func transitions(for key: String) async throws -> [JiraTransition] {
        let json = try await send(request(path: Self.path(for: key, suffix: "/transitions")))

        guard let object = json as? [String: Any],
              let raw = object["transitions"] as? [[String: Any]]
        else { throw JiraError.malformedResponse }

        return raw.compactMap(Self.transition(from:))
    }

    /// Moves the issue along one workflow edge. Jira answers 204 with no body,
    /// which `send` already reads as an empty object — the status code is the
    /// whole answer.
    func transition(key: String, to transitionID: String) async throws {
        var request = request(path: Self.path(for: key, suffix: "/transitions"), method: "POST")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["transition": ["id": transitionID]])

        _ = try await send(request)
    }

    /// Assigns the issue; a nil accountID unassigns it. 204, no body.
    func assign(key: String, accountID: String?) async throws {
        var request = request(path: Self.path(for: key, suffix: "/assignee"), method: "PUT")

        // Written even when there is nobody: {"accountId": null} is how Jira
        // spells "unassign", and omitting the key is not the same request.
        var body: [String: Any] = ["accountId": NSNull()]
        if let accountID { body["accountId"] = accountID }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        _ = try await send(request)
    }

    private static func transition(from raw: [String: Any]) -> JiraTransition? {
        guard let id = raw["id"] as? String else { return nil }
        // Jira filters these out by default; a defensive skip costs one check.
        guard raw["isAvailable"] as? Bool != false else { return nil }

        let name = raw["name"] as? String ?? id
        let to = raw["to"] as? [String: Any]
        let category = to?["statusCategory"] as? [String: Any]

        return JiraTransition(
            id: id,
            name: name,
            toStatus: to?["name"] as? String ?? name,
            toStatusCategory: category?["key"] as? String ?? "indeterminate",
            hasScreen: raw["hasScreen"] as? Bool ?? false,
            toStatusID: to?["id"] as? String
        )
    }

    static func path(for key: String, suffix: String) -> String {
        let escaped = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
        return issuePath + escaped + suffix
    }

    func browseURL(for key: String) -> URL {
        credentials.site.appendingPathComponent("browse").appendingPathComponent(key)
    }

    // MARK: - Transporte

    func request(path: String, method: String = "GET") -> URLRequest {
        let url = URL(string: credentials.site.absoluteString + path) ?? credentials.site
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(credentials.authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        return request
    }

    /// The decoded JSON body; an empty body (204) reads as an empty object.
    func send(_ request: URLRequest) async throws -> Any {
        let data = try await sendData(request)
        guard !data.isEmpty else { return [String: Any]() }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// The raw body of a successful response; every failure maps to a `JiraError`.
    func sendData(_ request: URLRequest) async throws -> Data {
        var attempt = 0

        while true {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw JiraError.malformedResponse }

            switch http.statusCode {
            case 200..<300:
                return data
            case 401, 403:
                throw JiraError.unauthorized
            case 429:
                let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 60
                guard attempt < maxRetries, wait <= maxRetryWait else { throw JiraError.rateLimited(retryAfter: wait) }
                attempt += 1
                try await retrySleep(wait)
            default:
                if let fields = Self.fieldErrors(from: data) { throw JiraError.fieldErrors(fields) }
                throw JiraError.http(status: http.statusCode, message: Self.message(from: data))
            }
        }
    }

    /// The `errors` object of a validation answer, when it has any entries.
    static func fieldErrors(from data: Data) -> [String: String]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errors = object["errors"] as? [String: Any]
        else { return nil }

        let messages = errors.compactMapValues { $0 as? String }
        return messages.isEmpty ? nil : messages
    }

    static func message(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let messages = object["errorMessages"] as? [String], let first = messages.first {
            return first
        }
        if let errors = object["errors"] as? [String: String], let first = errors.values.first {
            return first
        }
        return nil
    }

    // MARK: - Decodificação

    static func issue(from raw: [String: Any], storyPointsField: String? = nil) -> JiraIssue? {
        guard let key = raw["key"] as? String,
              let fields = raw["fields"] as? [String: Any]
        else { return nil }

        let status = fields["status"] as? [String: Any]
        let category = status?["statusCategory"] as? [String: Any]
        let parent = fields["parent"] as? [String: Any]

        return JiraIssue(
            key: key,
            summary: fields["summary"] as? String ?? key,
            status: status?["name"] as? String ?? "—",
            statusCategory: category?["key"] as? String ?? "indeterminate",
            type: (fields["issuetype"] as? [String: Any])?["name"] as? String ?? "Task",
            priority: (fields["priority"] as? [String: Any])?["name"] as? String,
            updated: (fields["updated"] as? String).flatMap(timestamp.date(from:)) ?? .distantPast,
            assigneeName: (fields["assignee"] as? [String: Any])?["displayName"] as? String,
            assigneeAccountID: (fields["assignee"] as? [String: Any])?["accountId"] as? String,
            reporterName: (fields["reporter"] as? [String: Any])?["displayName"] as? String,
            created: (fields["created"] as? String).flatMap(timestamp.date(from:)),
            labels: fields["labels"] as? [String] ?? [],
            // A missing key means the search never asked; a present one that is
            // null means Jira has no description. The window tells them apart.
            description: fields.keys.contains("description")
                ? JiraADF.plainText(from: fields["description"])
                : nil,
            statusID: status?["id"] as? String,
            dueDate: fields["duedate"] as? String,
            components: (fields["components"] as? [[String: Any]])?.compactMap { $0["name"] as? String },
            storyPoints: storyPointsField.flatMap { fields[$0] as? Double },
            parentKey: parent?["key"] as? String,
            parentSummary: (parent?["fields"] as? [String: Any])?["summary"] as? String,
            parentIsEpic: parent.map { JiraEpic.isEpic(issueType: ($0["fields"] as? [String: Any])?["issuetype"] as? [String: Any]) },
            subtasks: (fields["subtasks"] as? [[String: Any]])?.compactMap { JiraIssueRef(json: $0) },
            links: (fields["issuelinks"] as? [[String: Any]])?.compactMap { JiraIssueLink(json: $0) }
        )
    }

    /// O Jira manda `2026-08-07T14:02:11.123-0300`: fuso sem dois-pontos, que o
    /// `ISO8601DateFormatter` não aceita.
    static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return formatter
    }()
}
