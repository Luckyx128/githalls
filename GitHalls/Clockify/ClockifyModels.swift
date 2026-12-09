//
//  ClockifyModels.swift
//  GitHalls
//

import Foundation

struct ClockifyUser: Equatable, Codable {
    let id: String
    let name: String
    let activeWorkspaceID: String?
}

struct ClockifyWorkspace: Identifiable, Hashable, Codable {
    let id: String
    let name: String
}

struct ClockifyProject: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let clientName: String?

    /// How the picker shows it: "SIGRA WEB" or "SIGRA WEB · Client".
    var label: String { clientName.map { "\(name) · \($0)" } ?? name }
}

struct ClockifyTask: Identifiable, Hashable, Codable {
    let id: String
    let name: String
}

struct ClockifyTag: Identifiable, Hashable, Codable {
    let id: String
    let name: String
}

/// One time entry as Clockify answers it. A nil `end` is a running timer.
struct ClockifyTimeEntry: Identifiable, Equatable, Codable {
    let id: String
    let description: String
    let projectID: String?
    let taskID: String?
    let tagIDs: [String]
    let start: Date
    let end: Date?

    var isRunning: Bool { end == nil }
}

/// What a write sends. Leaving `end` out starts a timer instead of logging time.
struct ClockifyNewEntry: Equatable, Codable {
    var description: String
    var projectID: String?
    var taskID: String?
    var tagIDs: [String] = []
    var start: Date
    var end: Date?
}

enum ClockifyError: LocalizedError {
    case unauthorized
    case http(status: Int, message: String?)
    case malformedResponse
    case notConnected
    /// The hour's requests are spent; the next one may go at `until`.
    case rateLimited(until: Date)

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            "Clockify rejected the API key."
        case .http(let status, let message):
            message ?? "Clockify responded with \(status)."
        case .malformedResponse:
            "Clockify response was in an unexpected format."
        case .notConnected:
            "Clockify is not connected yet. Add your API key in Settings › Clockify."
        case .rateLimited(let until):
            "Clockify's hourly request limit is used up; it frees up at \(until.formatted(date: .omitted, time: .shortened))."
        }
    }

    /// Worth sending again later: the limit, Clockify having a bad moment, or
    /// no network. A refusal of the entry itself is not.
    nonisolated static func isRetryable(_ error: Error) -> Bool {
        switch error {
        case ClockifyError.rateLimited:
            return true
        case ClockifyError.http(let status, _):
            return status == 429 || status >= 500
        case let error as URLError:
            return [.notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                    .dnsLookupFailed, .timedOut, .internationalRoamingOff, .dataNotAllowed].contains(error.code)
        default:
            return false
        }
    }
}
