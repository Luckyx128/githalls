//
//  EpicViews.swift
//  GitHalls
//

import SwiftUI

/// The epic a card belongs to: a coloured dot and its title. The colour comes
/// from the key, so every card of one epic wears the same one.
struct EpicChip: View {
    let epic: JiraIssueRef

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(EpicChip.color(for: epic.key))
                .frame(width: 7, height: 7)
            Text(epic.summary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.caption)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(EpicChip.color(for: epic.key).opacity(0.15), in: Capsule())
        .help("Epic \(epic.key) — \(epic.summary)")
        .accessibilityLabel("Epic \(epic.summary)")
    }

    private static let palette: [Color] = [.purple, .blue, .teal, .green, .orange, .pink, .indigo, .mint, .brown, .cyan]

    /// Stable across launches: `hashValue` is seeded per process, this is not.
    static func color(for key: String) -> Color {
        let sum = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fff_ffff }
        return palette[sum % palette.count]
    }
}

/// The epic entries of a menu: none, then every open epic, the current one
/// ticked. The current one is kept even when closed, so it can be seen.
struct EpicMenuItems: View {
    let issue: JiraIssue
    let epics: [JiraIssueRef]
    let onChoose: (JiraIssueRef?) -> Void

    private var choices: [JiraIssueRef] {
        guard let current = issue.epic, !epics.contains(where: { $0.key == current.key }) else { return epics }
        return [current] + epics
    }

    var body: some View {
        Picker("Epic", selection: Binding(
            get: { issue.epic?.key },
            set: { key in
                guard key != issue.epic?.key else { return }
                onChoose(key.flatMap { key in choices.first { $0.key == key } })
            }
        )) {
            Text("No epic").tag(String?.none)
            if !choices.isEmpty { Divider() }
            ForEach(choices) { epic in
                Text("\(epic.summary) · \(epic.key)").tag(String?.some(epic.key))
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}

/// The issue window's epic row: shows the epic, and a click opens a searchable
/// list — a project can have more epics than a menu reads well.
struct EpicPickerButton: View {
    let issue: JiraIssue
    @Bindable var viewModel: JiraViewModel
    let onChanged: (JiraIssueRef?) -> Void

    @State private var isPicking = false
    @State private var query = ""
    @State private var loaded: JiraProjectEpics?
    @State private var loadError: String?

    private var isBusy: Bool { viewModel.busyIssues.contains(issue.key) }

    var body: some View {
        Button {
            isPicking = true
        } label: {
            if let epic = issue.epic {
                EpicChip(epic: epic)
            } else {
                Text("None").foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .disabled(isBusy)
        .help("Choose the epic")
        .popover(isPresented: $isPicking, arrowEdge: .bottom) { picker }
    }

    private var filtered: [JiraIssueRef] {
        let epics = loaded?.epics ?? []
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return epics }
        return epics.filter {
            $0.summary.localizedCaseInsensitiveContains(text) || $0.key.localizedCaseInsensitiveContains(text)
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search epics", text: $query)
                .textFieldStyle(.roundedBorder)

            if let loadError {
                Text(loadError).font(.callout).foregroundStyle(.red)
            } else if loaded == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else {
                List {
                    if issue.epic != nil, query.isEmpty {
                        row(nil)
                    }
                    ForEach(filtered) { row($0) }
                }
                .listStyle(.plain)
                .frame(height: 240)
                .overlay {
                    if filtered.isEmpty {
                        Text(query.isEmpty ? "This project has no open epics." : "No epic matches.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 320)
        .task {
            do {
                loaded = try await viewModel.epics(forProject: JiraIssueKey.project(of: issue.key))
            } catch {
                loadError = error.localizedDescription
            }
        }
    }

    private func row(_ epic: JiraIssueRef?) -> some View {
        Button {
            isPicking = false
            Task {
                if await viewModel.setEpic(issue, epic) { onChanged(epic) }
            }
        } label: {
            HStack(spacing: 6) {
                if let epic {
                    Circle().fill(EpicChip.color(for: epic.key)).frame(width: 7, height: 7)
                    Text(epic.summary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(epic.key).font(.caption).fontDesign(.monospaced).foregroundStyle(.secondary)
                } else {
                    Text("Remove from epic").foregroundStyle(.secondary)
                    Spacer()
                }
                if epic?.key == issue.epic?.key, epic != nil {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
