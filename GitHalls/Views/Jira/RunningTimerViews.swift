//
//  RunningTimerViews.swift
//  GitHalls
//

import SwiftUI

/// The running timer, Jira's or Clockify's, small enough for the line under the toolbar:
/// a pulsing dot, the time, what it is for, and Stop. There so a timer left
/// running is hard to miss, whichever issue it is for.
struct RunningTimerPill: View {
    let tracker: TimeTracker

    var body: some View {
        if let running = tracker.running {
            HStack(spacing: 6) {
                Image(systemName: "record.circle")
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(ClockifyViewModel.clock(context.date.timeIntervalSince(running.start)))
                        .monospacedDigit()
                }
                Text(running.description.isEmpty ? "No description" : running.description)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 220, alignment: .leading)
                Button {
                    Task { await tracker.stop() }
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.borderless)
                .pointerStyle(.link)
                .disabled(tracker.isWriting)
                .help("Stop the timer and log the time in \(tracker.destinationName)")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.red.opacity(0.1), in: Capsule())
            .help("\(tracker.serviceName) timer running: \(running.description)")
        }
    }
}

/// The running timer at the top of the menu bar panel, with Stop.
struct MenuBarTimerSection: View {
    let tracker: TimeTracker

    var body: some View {
        if let running = tracker.running {
            HStack(spacing: 8) {
                Image(systemName: "record.circle")
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse)
                VStack(alignment: .leading, spacing: 2) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(ClockifyViewModel.clock(context.date.timeIntervalSince(running.start)))
                            .font(.headline.monospacedDigit())
                    }
                    Text(running.description.isEmpty ? "No description" : running.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Button("Stop") {
                    Task { await tracker.stop() }
                }
                .disabled(tracker.isWriting)
                .help("Stop the timer and log the time in \(tracker.destinationName)")
            }
            .padding(12)
            .background(.red.opacity(0.08))
        }
    }
}
