//
//  KanbanCardView.swift
//  GitHalls
//

import SwiftUI

/// KEY · type · priority, the title, and who has it. Click opens it, right-click
/// moves it, and a drag onto another column moves it too.
struct KanbanCardView: View {
    let issue: JiraIssue
    @Bindable var viewModel: JiraViewModel

    /// Where the accessibility moves can go.
    let otherColumns: [String]
    let shakeCount: Int
    let onOpen: () -> Void
    let onMove: (String) -> Void

    /// Cancelled when the pointer leaves, so crossing the board asks Jira nothing.
    @State private var hoverTask: Task<Void, Never>?
    @State private var isHovering = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(IssueLinkCoordinator.self) private var link

    private var isBusy: Bool { viewModel.busyIssues.contains(issue.key) }
    private var motion: KanbanMotion { KanbanMotion(reduced: reduceMotion) }

    var body: some View {
        Button(action: onOpen) { content }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("\(issue.key) — \(issue.summary)")
            .opacity(isBusy ? 0.5 : 1)
            .disabled(isBusy)
            .scaleEffect(isHovering && !isBusy ? 1.015 : 1)
            .shadow(color: .black.opacity(isHovering ? 0.18 : 0.06), radius: isHovering ? 6 : 1.5, y: isHovering ? 3 : 1)
            .animation(motion.spring, value: isHovering)
            .modifier(KanbanShake(count: CGFloat(shakeCount)))
            .animation(motion.shake, value: shakeCount)
            .draggable(KanbanDragItem.card(key: issue.key)) {
                content
                    .frame(width: 264)
                    .scaleEffect(1.04)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
            }
            .onHover { hovering in
                isHovering = hovering
                prefetchOnRest(hovering)
            }
            .contextMenu { menu }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Drag to another column to move it")
            .accessibilityActions {
                if !isBusy {
                    ForEach(otherColumns, id: \.self) { status in
                        Button("Move to \(status)") { onMove(status) }
                    }
                }
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(issue.summary)
                .font(.rowPrimary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let epic = issue.epic {
                EpicChip(epic: epic)
            }

            HStack(spacing: 6) {
                Text(metaLine)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                branchBadge
            }
            .font(.callout)

            if let assignee = issue.assigneeName {
                Text(assignee)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
    }

    /// A right-click has to be instant, and a macOS menu cannot be filled in
    /// after it opens — so the moves are fetched while the pointer rests on the
    /// card, which is what always precedes the right-click. One request per card
    /// actually pointed at, and the cache makes a second look free.
    private func prefetchOnRest(_ hovering: Bool) {
        hoverTask?.cancel()

        guard hovering else {
            hoverTask = nil
            return
        }

        hoverTask = Task {
            // A pointer crossing the board is not a request for anything.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }

            async let moves: Void = viewModel.prefetchTransitions(for: issue)
            async let epics: Void = viewModel.prefetchEpics(for: issue)
            _ = await (moves, epics)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Open Issue", action: onOpen)

        if let transitions = viewModel.cachedTransitions(for: issue) {
            if transitions.isEmpty {
                Button("No moves available") {}.disabled(true)
            } else {
                ForEach(transitions) { transition in
                    Button(moveTitle(transition, among: transitions)) {
                        Task { await viewModel.move(issue, to: transition) }
                    }
                }
            }
        } else {
            Button("Loading moves…") {}.disabled(true)
        }

        epicItems

        branchLinkItems

        if let mine = viewModel.myAccountID, issue.assigneeAccountID == mine {
            Button("Assigned to you") {}.disabled(true)
        } else {
            Button("Assign to me") {
                Task { await viewModel.assignToMe(issue) }
            }
        }
    }

    /// The epic submenu, read from what the hover fetched.
    @ViewBuilder
    private var epicItems: some View {
        if viewModel.canHaveEpic(issue) {
            Divider()
            if let loaded = viewModel.cachedEpics(for: issue) {
                Menu("Epic") {
                    EpicMenuItems(issue: issue, epics: loaded.epics) { epic in
                        Task { await viewModel.setEpic(issue, epic) }
                    }
                }
            } else {
                Button("Loading epics…") {}.disabled(true)
            }
        }
    }

    /// The ellipsis is Jira's own convention for "this one asks for more".
    private func moveTitle(_ transition: JiraTransition, among all: [JiraTransition]) -> String {
        "Move to " + JiraWorkflow.label(for: transition, among: all) + (transition.hasScreen ? "…" : "")
    }

    /// The key first, since it is what people say out loud.
    /// Link this card to the branch checked out, or take back a hand link —
    /// two cards can ride the same branch.
    @ViewBuilder
    private var branchLinkItems: some View {
        if let branch = link.repository.currentBranch, let repositoryURL = link.repository.repositoryURL {
            Divider()
            if link.isManual(issue.key, branch: branch, in: repositoryURL) {
                Button("Unlink from \(branch)") {
                    Task { await link.unlink(issue.key, fromBranch: branch, in: repositoryURL) }
                }
            } else if !link.currentKeys.contains(issue.key) {
                Button("Link to \(branch)") {
                    Task { _ = await link.link(issue.key, toBranch: branch, in: repositoryURL) }
                }
            }
            Divider()
        }
    }

    /// A branch named for this issue exists in the open repository; filled when
    /// it is the one checked out.
    @ViewBuilder
    private var branchBadge: some View {
        if link.currentKeys.contains(issue.key) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(.tint)
                .help("You are on this issue's branch")
        } else if link.keysWithBranches.contains(issue.key) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(.tertiary)
                .help("This issue has a branch in this repository")
        }
    }

    private var metaLine: String {
        [issue.key, issue.type, issue.priority].compactMap { $0 }.joined(separator: " · ")
    }
}
