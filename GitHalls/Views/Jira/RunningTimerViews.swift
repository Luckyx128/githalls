//
//  RunningTimerViews.swift
//  GitHalls
//

import SwiftUI

/// The running Clockify timer, small enough for the line under the toolbar:
/// a pulsing dot, the time, what it is for, and Stop. There so a timer left
/// running is hard to miss, whichever issue it is for.
struct RunningTimerPill: View {
    @Bindable var clockify: ClockifyViewModel

    var body: some View {
        if let running = clockify.running {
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
                    Task { _ = await clockify.stopTimer() }
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.borderless)
                .pointerStyle(.link)
                .disabled(clockify.isWriting)
                .help("Stop the timer and save the entry to Clockify")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.red.opacity(0.1), in: Capsule())
            .help("Clockify timer running: \(running.description)")
        }
    }
}

/// The running timer at the top of the menu bar panel, with Stop.
struct MenuBarTimerSection: View {
    @Bindable var clockify: ClockifyViewModel

    var body: some View {
        if let running = clockify.running {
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
                    Task { _ = await clockify.stopTimer() }
                }
                .disabled(clockify.isWriting)
                .help("Stop the timer and save the entry to Clockify")
            }
            .padding(12)
            .background(.red.opacity(0.08))
        }
    }
}
