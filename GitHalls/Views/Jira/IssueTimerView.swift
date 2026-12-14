//
//  IssueTimerView.swift
//  GitHalls
//

import SwiftUI

/// Start and Stop for the app's own timer on one issue. Stop logs the time on
/// the issue as a worklog, so the list above it gains a line.
struct IssueTimerView: View {
    let issueKey: String
    let summary: String
    let timer: JiraTimer
    @Bindable var jiraViewModel: JiraViewModel

    var body: some View {
        HStack(spacing: 8) {
            if let running = timer.running, running.issueKey == issueKey {
                Image(systemName: "record.circle")
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(ClockifyViewModel.clock(context.date.timeIntervalSince(running.start)))
                        .monospacedDigit()
                }
                Text("since \(running.start.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Stop and Log") { Task { await stop() } }
                    .disabled(timer.isWriting)
                    .help("Stop the timer and log the time on \(issueKey), to the nearest minute")
            } else {
                Button {
                    Task { await start() }
                } label: {
                    Label("Start Timer", systemImage: "play.fill")
                }
                .disabled(timer.isWriting)
                .help(startHelp)
                if let other = timer.running {
                    Text("\(other.issueKey) is being timed")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .font(.callout)

        if let message = timer.errorMessage {
            Text(message).font(.callout).foregroundStyle(.red)
        }
    }

    private var startHelp: String {
        guard let other = timer.running else { return "Time \(issueKey); Stop logs the time here" }
        return "Stop the \(other.issueKey) timer, log its time there, and time \(issueKey)"
    }

    private func start() async {
        let other = timer.running?.issueKey
        await timer.start(key: issueKey, summary: summary)
        if let other { try? await jiraViewModel.loadWorklogs(for: other) }
    }

    private func stop() async {
        await timer.stop()
        try? await jiraViewModel.loadWorklogs(for: issueKey)
    }
}
