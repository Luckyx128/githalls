//
//  StopTimerIntent.swift
//  GitHallsWidget
//

import AppIntents
import AppKit

/// The widget's Stop button. The widget cannot reach the Clockify key, so the
/// app stops the timer: a notification when it runs, a link that launches it
/// when it does not.
struct StopTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Clockify Timer"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        if await Self.appIsRunning() {
            WidgetLink.postStopTimer()
        } else {
            await MainActor.run { _ = NSWorkspace.shared.open(WidgetLink.stopTimer) }
        }
        return .result()
    }

    /// "luckxy.tech.GitHalls" from "luckxy.tech.GitHalls.Widget".
    @MainActor
    private static func appIsRunning() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier?.split(separator: ".").dropLast().joined(separator: ".")
        else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty
    }
}
