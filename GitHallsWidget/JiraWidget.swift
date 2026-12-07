//
//  JiraWidget.swift
//  GitHallsWidget
//

import SwiftUI
import WidgetKit

struct JiraEntry: TimelineEntry {
    let date: Date
    let snapshot: JiraWidgetSnapshot?
}

struct JiraProvider: TimelineProvider {
    func placeholder(in context: Context) -> JiraEntry {
        JiraEntry(date: .now, snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (JiraEntry) -> Void) {
        let stored = WidgetSnapshotStore.read(JiraWidgetSnapshot.self, from: WidgetSnapshotStore.jiraFile)
        completion(JiraEntry(date: .now, snapshot: stored ?? (context.isPreview ? .preview : nil)))
    }

    /// The app asks Jira every few minutes and reloads when the answer changes.
    /// The one thing that moves on its own is the days left, at midnight.
    func getTimeline(in context: Context, completion: @escaping (Timeline<JiraEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.read(JiraWidgetSnapshot.self, from: WidgetSnapshotStore.jiraFile)
        let now = Date.now
        let midnight = Calendar.current.nextDate(
            after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime
        ) ?? now.addingTimeInterval(86_400)
        completion(Timeline(
            entries: [JiraEntry(date: now, snapshot: snapshot), JiraEntry(date: midnight, snapshot: snapshot)],
            policy: .atEnd
        ))
    }
}

struct JiraWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.jira, provider: JiraProvider()) { entry in
            JiraWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Jira Issues")
        .description("Your issues in the current sprint: what is in progress, what is left, and how far the sprint got.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct JiraWidgetView: View {
    typealias Issue = JiraWidgetSnapshot.Issue

    let entry: JiraEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            if !snapshot.isConnected {
                OpenGitHallsHint(systemImage: "checklist", text: "Connect Jira in GitHalls Settings")
            } else if family == .systemSmall {
                small(snapshot)
                    .widgetURL(snapshot.homeURL.flatMap(URL.init(string:)))
            } else {
                list(snapshot)
            }
        } else {
            OpenGitHallsHint(systemImage: "checklist", text: "Open GitHalls to show your Jira issues")
        }
    }

    // MARK: Small

    private func small(_ snapshot: JiraWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title(snapshot)
            if let left = daysLeft(snapshot) {
                Text(left)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            count(snapshot.inProgressCount, "in progress", systemImage: "circle.lefthalf.filled", tint: .blue)
            count(snapshot.toDoCount, "to do", systemImage: "circle", tint: .secondary)
            if snapshot.sprint != nil {
                progress(snapshot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func count(_ value: Int, _ label: LocalizedStringKey, systemImage: String, tint: some ShapeStyle) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .widgetAccentable()
            Text("\(value)")
                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Medium and large

    private var rowLimit: Int { family == .systemLarge ? 8 : 3 }

    private func list(_ snapshot: JiraWidgetSnapshot) -> some View {
        let shown = Array(snapshot.issues.prefix(rowLimit))
        let sectioned = family == .systemLarge
        let inProgress = shown.filter { $0.category == .inProgress }
        let toDo = shown.filter { $0.category == .toDo }

        return VStack(alignment: .leading, spacing: 0) {
            header(snapshot)
                .padding(.bottom, sectioned ? 6 : 4)
            if shown.isEmpty {
                OpenGitHallsHint(
                    systemImage: "checkmark.circle",
                    text: snapshot.sprint == nil ? "Nothing assigned to you" : "Nothing left in the sprint"
                )
            } else if sectioned {
                if !inProgress.isEmpty {
                    sectionTitle("In progress", count: snapshot.inProgressCount)
                    ForEach(inProgress) { row($0) }
                }
                if !toDo.isEmpty {
                    sectionTitle("To do", count: snapshot.toDoCount)
                        .padding(.top, inProgress.isEmpty ? 0 : 6)
                    ForEach(toDo) { row($0) }
                }
            } else {
                ForEach(shown) { row($0) }
            }
            Spacer(minLength: 0)
        }
    }

    private func header(_ snapshot: JiraWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                title(snapshot)
                if let left = daysLeft(snapshot) {
                    Text("· \(left)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if snapshot.sprint != nil {
                    Text("\(snapshot.doneCount)/\(snapshot.totalCount) done")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(snapshot.totalCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if snapshot.sprint != nil && family == .systemLarge {
                progress(snapshot)
            }
        }
    }

    private func title(_ snapshot: JiraWidgetSnapshot) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "checklist")
                .widgetAccentable()
            Text(snapshot.sprint?.name ?? String(localized: "My issues"))
                .lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
    }

    private func progress(_ snapshot: JiraWidgetSnapshot) -> some View {
        ProgressView(value: Double(snapshot.doneCount), total: Double(max(snapshot.totalCount, 1)))
            .progressViewStyle(.linear)
            .tint(.green)
    }

    private func sectionTitle(_ text: LocalizedStringKey, count: Int) -> some View {
        HStack(spacing: 4) {
            Text(text)
            Text("\(count)")
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .font(.caption2.weight(.semibold))
        .textCase(.uppercase)
        .foregroundStyle(.secondary)
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func row(_ issue: Issue) -> some View {
        if let url = URL(string: issue.url) {
            Link(destination: url) {
                JiraIssueRow(issue: issue)
            }
            .frame(maxHeight: 40)
        }
    }

    /// "3 days left", "Last day", "Ended": midnight to midnight, so it
    /// changes with the date and not mid-afternoon.
    private func daysLeft(_ snapshot: JiraWidgetSnapshot) -> String? {
        guard let days = snapshot.sprint?.daysLeft(from: entry.date) else { return nil }
        switch days {
        case ..<0: return String(localized: "Ended")
        case 0: return String(localized: "Last day")
        case 1: return String(localized: "1 day left")
        default: return String(localized: "\(days) days left")
        }
    }
}

/// An issue on one line: its type, its title, and where it stands.
struct JiraIssueRow: View {
    let issue: JiraWidgetSnapshot.Issue

    var body: some View {
        HStack(spacing: 8) {
            JiraIssueTypeIcon(type: issue.type)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(issue.summary)
                    .font(.callout)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(issue.key)
                        .monospaced()
                    Text("·")
                    Text(issue.status)
                        .fontWeight(issue.category == .inProgress ? .semibold : .regular)
                        .foregroundStyle(issue.category == .inProgress ? AnyShapeStyle(.blue) : AnyShapeStyle(.secondary))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 5)
        .background {
            // What you are on now stands out from what is left.
            if issue.category == .inProgress {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.blue.opacity(0.14))
            }
        }
        .contentShape(Rectangle())
    }
}

/// Jira's issue types by the names sites give them, English or Portuguese.
/// A type it does not know gets a plain dot.
struct JiraIssueTypeIcon: View {
    let type: String

    var body: some View {
        let (symbol, color) = Self.style(for: type)
        Image(systemName: symbol)
            .foregroundStyle(color)
    }

    static func style(for type: String) -> (String, Color) {
        let name = type.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        if name.contains("bug") || name.contains("defeito") { return ("ladybug.fill", .red) }
        if name.contains("sub") { return ("square.on.square", .blue) }
        if name.contains("epic") || name.contains("epico") { return ("bolt.fill", .purple) }
        if name.contains("story") || name.contains("historia") { return ("bookmark.fill", .green) }
        if name.contains("task") || name.contains("tarefa") { return ("checkmark.square.fill", .blue) }
        return ("circle.fill", .secondary)
    }
}

extension JiraWidgetSnapshot {
    static let preview: JiraWidgetSnapshot = {
        func issue(_ key: String, _ summary: String, _ status: String, _ category: Issue.Category,
                   type: String = "Tarefa") -> Issue {
            Issue(key: key, summary: summary, status: status, category: category, type: type,
                  url: "https://example.atlassian.net/browse/\(key)")
        }
        return JiraWidgetSnapshot(
            isConnected: true,
            sprint: Sprint(name: "Sprint 42", endDate: Calendar.current.date(byAdding: .day, value: 3, to: .now)),
            issues: [
                issue("SWEB-7827", "Front da ordem de serviço", "Em desenvolvimento", .inProgress, type: "História"),
                issue("SWEB-7810", "Ajusta filtro de MTR por período", "Code review", .inProgress),
                issue("SWEB-7831", "Timeout na emissão de CDF", "A fazer", .toDo, type: "Bug"),
                issue("SWEB-7840", "Etiquetas de resíduo no PDV", "A fazer", .toDo),
                issue("SWEB-7842", "Validar CNPJ do gerador", "A fazer", .toDo, type: "Subtarefa")
            ],
            doneCount: 4, totalCount: 9,
            homeURL: "https://example.atlassian.net/jira/your-work",
            updatedAt: .now
        )
    }()
}

#Preview(as: .systemSmall) {
    JiraWidget()
} timeline: {
    JiraEntry(date: .now, snapshot: .preview)
}

#Preview(as: .systemMedium) {
    JiraWidget()
} timeline: {
    JiraEntry(date: .now, snapshot: .preview)
}

#Preview(as: .systemLarge) {
    JiraWidget()
} timeline: {
    JiraEntry(date: .now, snapshot: .preview)
}
