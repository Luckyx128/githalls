//
//  EntryPoint.swift
//  GitHalls
//

import SwiftUI

/// The app's executable doubles as its command line: run as
/// `githalls clockify …` or `githalls jira …` it answers and exits, anything else opens the app.
@main
enum EntryPoint {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let rest = Array(arguments.dropFirst())
        switch arguments.first {
        case "clockify": Task { exit(await ClockifyCommand.run(rest)) }
        case "jira": Task { exit(await JiraCommand.run(rest)) }
        default: return GitHallsApp.main()
        }
        dispatchMain()
    }
}
