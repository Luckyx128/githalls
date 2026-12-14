//
//  JiraClient+Files.swift
//  GitHalls
//

import Foundation

/// Worklogs and attachments.
extension JiraClient {
    // MARK: - Worklogs

    /// The issue's worklogs; with bounds, only those started between them.
    func worklogs(key: String, startedAfter: Date? = nil, startedBefore: Date? = nil) async throws -> [JiraWorklog] {
        var query: [String: String] = [:]
        if let startedAfter { query["startedAfter"] = Self.milliseconds(startedAfter) }
        if let startedBefore { query["startedBefore"] = Self.milliseconds(startedBefore) }
        return try await objects(path: Self.path(for: key, suffix: "/worklog"), key: "worklogs", query: query)
            .compactMap(JiraWorklog.init(json:))
    }

    /// Every worklog this account started in `[from, to)`, on any issue, with
    /// the issue it belongs to. Jira finds the issues; each is then asked for
    /// its own worklogs, because search does not return them all.
    /// Search sees a new worklog only seconds later: `alsoIssues` are asked
    /// directly, so time just logged on them is never missed.
    func myWorklogs(from: Date, to: Date, alsoIssues: [String] = []) async throws -> [(issue: String, worklog: JiraWorklog)] {
        let me = try await myself().accountID
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        // worklogDate counts whole days; a day each side covers time zones.
        let jql = """
            worklogAuthor = currentUser() AND worklogDate >= "\(day.string(from: from.addingTimeInterval(-86_400)))" \
            AND worklogDate <= "\(day.string(from: to.addingTimeInterval(86_400)))"
            """
        var found: [(issue: String, worklog: JiraWorklog)] = []
        var keys = try await search(jql: jql, limit: 500).map(\.key)
        keys += alsoIssues.filter { !keys.contains($0) }
        for key in keys {
            for log in try await worklogs(key: key, startedAfter: from.addingTimeInterval(-86_400), startedBefore: to)
            where log.author?.accountID == me {
                guard let started = log.started, started < to, log.end.map({ $0 > from }) == true else { continue }
                found.append((key, log))
            }
        }
        return found.sorted { ($0.worklog.started ?? .distantPast) < ($1.worklog.started ?? .distantPast) }
    }

    /// Logs time on an issue. Jira lowers the remaining estimate by it, as its
    /// own Save does. Watchers are not mailed: a day's import would send dozens.
    func addWorklog(key: String, seconds: Int, started: Date? = nil, comment: String? = nil) async throws -> JiraWorklog {
        var body: [String: Any] = ["timeSpentSeconds": seconds]
        if let started { body["started"] = Self.timestamp.string(from: started) }
        if let comment, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["comment"] = JiraADF.document(from: comment)
        }

        var request = request(path: Self.path(for: key, suffix: "/worklog?notifyUsers=false"), method: "POST")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        guard let object = try await send(request) as? [String: Any], let worklog = JiraWorklog(json: object)
        else { throw JiraError.malformedResponse }
        return worklog
    }

    static func milliseconds(_ date: Date) -> String {
        String(Int64((date.timeIntervalSince1970 * 1000).rounded()))
    }

    func deleteWorklog(key: String, id: String) async throws {
        _ = try await send(request(path: Self.path(for: key, suffix: "/worklog/" + Self.escape(id)), method: "DELETE"))
    }

    // MARK: - Attachments

    func attachments(key: String) async throws -> [JiraAttachment] {
        let path = Self.path(for: key, suffix: "") + "?fields=attachment"
        guard let object = try await send(request(path: path)) as? [String: Any],
              let fields = object["fields"] as? [String: Any]
        else { throw JiraError.malformedResponse }

        return (fields["attachment"] as? [[String: Any]] ?? []).compactMap(JiraAttachment.init(json:))
    }

    /// Uploads one file as multipart form data; answers what Jira stored.
    func uploadAttachment(key: String, filename: String, data: Data, mimeType: String) async throws -> [JiraAttachment] {
        let boundary = "GitHalls-" + UUID().uuidString
        let safeName = filename.replacingOccurrences(of: "\"", with: "_").replacingOccurrences(of: "\r", with: "_")
            .replacingOccurrences(of: "\n", with: "_")

        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = request(path: Self.path(for: key, suffix: "/attachments"), method: "POST")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        // Without this Jira refuses the upload as a possible cross-site request.
        request.setValue("no-check", forHTTPHeaderField: "X-Atlassian-Token")
        request.timeoutInterval = 120
        request.httpBody = body

        guard let raw = try await send(request) as? [[String: Any]] else { throw JiraError.malformedResponse }
        return raw.compactMap(JiraAttachment.init(json:))
    }

    /// The file's bytes. Credentials only go to the site itself: an attachment
    /// URL that points elsewhere is refused rather than sent a token.
    func downloadAttachment(_ attachment: JiraAttachment) async throws -> Data {
        guard attachment.contentURL.host?.lowercased() == credentials.site.host?.lowercased() else {
            throw JiraError.malformedResponse
        }

        var request = URLRequest(url: attachment.contentURL)
        request.setValue(credentials.authorization, forHTTPHeaderField: "Authorization")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 120
        return try await sendData(request)
    }

    func deleteAttachment(id: String) async throws {
        _ = try await send(request(path: "/rest/api/3/attachment/" + Self.escape(id), method: "DELETE"))
    }
}
