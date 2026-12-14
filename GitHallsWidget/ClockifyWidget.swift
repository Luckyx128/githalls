//
//  ClockifyWidget.swift
//  GitHallsWidget
//

import AppIntents
import SwiftUI
import WidgetKit

struct ClockifyEntry: TimelineEntry {
    let date: Date
    /// Nil when the app never wrote one.
    let snapshot: ClockifyWidgetSnapshot?
}

struct ClockifyProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClockifyEntry {
        ClockifyEntry(date: .now, snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (ClockifyEntry) -> Void) {
        let stored = WidgetSnapshotStore.read(ClockifyWidgetSnapshot.self, from: WidgetSnapshotStore.clockifyFile)
        completion(ClockifyEntry(date: .now, snapshot: stored ?? (context.isPreview ? .preview : nil)))
    }

    /// The running time counts by itself; the app reloads when the timer
    /// starts or stops. One more entry at midnight starts the day's total over.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ClockifyEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.read(ClockifyWidgetSnapshot.self, from: WidgetSnapshotStore.clockifyFile)
        let now = Date.now
        let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400 + 1)
        let entries = [ClockifyEntry(date: now, snapshot: snapshot), ClockifyEntry(date: midnight, snapshot: snapshot)]
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct ClockifyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.clockify, provider: ClockifyProvider()) { entry in
            ClockifyWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
                .widgetURL(WidgetLink.showClockify)
        }
        .configurationDisplayName("Timer")
        .description("The running timer, with Stop, and the time logged today.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ClockifyWidgetView: View {
    let entry: ClockifyEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            if !snapshot.isConnected {
                OpenGitHallsHint(systemImage: "timer", text: "Connect \(service) in GitHalls › Settings")
            } else if let running = snapshot.running {
                runningView(running, snapshot)
            } else {
                idleView(snapshot)
            }
        } else {
            OpenGitHallsHint(systemImage: "timer", text: "Open GitHalls to show your timer")
        }
    }

    /// Snapshots from before Jira could keep the time were Clockify's.
    private var service: String { entry.snapshot?.service ?? "Clockify" }

    // MARK: Running

    @ViewBuilder
    private func runningView(_ running: ClockifyWidgetSnapshot.Running, _ snapshot: ClockifyWidgetSnapshot) -> some View {
        switch family {
        case .systemMedium:
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    header
                    elapsed(running)
                    description(running, lines: 2)
                    if let project = running.projectName {
                        Text(project)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Today")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    todayTotal(snapshot)
                        .font(.title3.weight(.semibold).monospacedDigit())
                    Spacer(minLength: 0)
                    stopButton
                }
            }
        default:
            VStack(alignment: .leading, spacing: 4) {
                header
                elapsed(running)
                description(running, lines: 2)
                Spacer(minLength: 0)
                HStack(alignment: .lastTextBaseline) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Today")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        todayTotal(snapshot)
                            .font(.caption.monospacedDigit())
                    }
                    Spacer(minLength: 4)
                    stopButton
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "record.circle")
                .foregroundStyle(.red)
                .widgetAccentable()
            Text(service)
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.medium))
    }

    private func elapsed(_ running: ClockifyWidgetSnapshot.Running) -> some View {
        Text(running.start, style: .timer)
            .font(.system(.title, design: .rounded).weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private func description(_ running: ClockifyWidgetSnapshot.Running, lines: Int) -> some View {
        Text(running.description.isEmpty ? String(localized: "No description") : running.description)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(lines)
    }

    /// Counts up with the running timer, from what was already logged today.
    @ViewBuilder
    private func todayTotal(_ snapshot: ClockifyWidgetSnapshot) -> some View {
        if let start = snapshot.totalTimerStart(on: entry.date) {
            Text(start, style: .timer)
        } else {
            Text(Self.duration(snapshot.logged(on: entry.date)))
        }
    }

    private var stopButton: some View {
        Button(intent: StopTimerIntent()) {
            Label("Stop", systemImage: "stop.fill")
                .font(.caption.weight(.medium))
        }
        .tint(.red)
    }

    // MARK: Idle

    private func idleView(_ snapshot: ClockifyWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "timer")
                    .widgetAccentable()
                Text(service)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            Text("No timer running")
                .font(.callout)
            Spacer(minLength: 0)
            Text("Today")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(Self.duration(snapshot.logged(on: entry.date)))
                .font(.system(.title, design: .rounded).weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "3h 25m".
    static func duration(_ interval: TimeInterval) -> String {
        Duration.seconds(max(0, interval.rounded(.down)))
            .formatted(.units(allowed: [.hours, .minutes], width: .narrow, zeroValueUnits: .show(length: 1)))
    }
}

extension ClockifyWidgetSnapshot {
    static let preview = ClockifyWidgetSnapshot(
        isConnected: true,
        running: Running(description: "[SWEB-6851]: (Front) Melhoria pdf", projectName: "SIGRA WEB", start: .now.addingTimeInterval(-3_905)),
        day: Calendar.current.startOfDay(for: .now),
        loggedToday: 4 * 3_600 + 20 * 60,
        updatedAt: .now
    )
}

#Preview(as: .systemSmall) {
    ClockifyWidget()
} timeline: {
    ClockifyEntry(date: .now, snapshot: .preview)
}

#Preview(as: .systemMedium) {
    ClockifyWidget()
} timeline: {
    ClockifyEntry(date: .now, snapshot: .preview)
}
