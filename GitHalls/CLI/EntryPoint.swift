//
//  EntryPoint.swift
//  GitHalls
//

import SwiftUI

/// The app's executable doubles as its command line: run as
/// `githalls clockify …` it answers and exits, anything else opens the app.
@main
enum EntryPoint {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.first == "clockify" else { return GitHallsApp.main() }

        Task { exit(await ClockifyCommand.run(Array(arguments.dropFirst()))) }
        dispatchMain()
    }
}
