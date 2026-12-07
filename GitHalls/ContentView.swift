//
//  ContentView.swift
//  GitHalls
//
//  Created by Lucas de Amorim on 26/08/26.
//

import SwiftUI

struct ContentView: View {
    @Bindable var viewModel: RepositoryViewModel
    @Bindable var jiraViewModel: JiraViewModel
    @Bindable var pullRequestsViewModel: PullRequestsViewModel
    @Environment(IssueLinkCoordinator.self) private var issueLink

    /// What the branch's issue depends on: the same branch name in another
    /// repository is another branch.
    private struct BranchIdentity: Equatable {
        let repository: URL?
        let branch: String?
    }

    @State private var showBranchSwitcher = false
    @State private var showWorktreeSwitcher = false
    @State private var sheet: ContentSheet?

    /// What the toolbar has to fit in: the detail column, and the width of
    /// every item that always stays. The actions take what is left.
    @State private var detailWidth: CGFloat = 0
    @State private var fixedItemWidths: [String: CGFloat] = [:]

    /// Everything the toolbar can put on screen. One piece of state instead of
    /// four booleans, and one place to attach the presentations to — a `.sheet`
    /// hung off a toolbar item is presented by a view that may not be in the
    /// hierarchy when the menu holding it closes.
    private enum ContentSheet: String, Identifiable {
        case clone, merge, createPullRequest
        var id: String { rawValue }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                modePicker

                Divider()

                switch viewModel.sidebarMode {
                case .changes:
                    ChangesSidebarView(viewModel: viewModel)
                case .history:
                    HistorySidebarView(viewModel: viewModel)
                case .kanban:
                    KanbanSidebarView(viewModel: jiraViewModel)
                case .pullRequests:
                    PullRequestsSidebarView(viewModel: pullRequestsViewModel)
                }
            }
            // Capped: past this the detail runs out of room and the split
            // view grows the window instead, pushing it off the screen.
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 420)
        } detail: {
            Group {
                switch viewModel.sidebarMode {
                case .changes:
                    DiffDetailView(viewModel: viewModel)
                case .history:
                    CommitDetailView(viewModel: viewModel)
                case .kanban:
                    KanbanBoardView(viewModel: jiraViewModel)
                case .pullRequests:
                    PullRequestsListView(viewModel: pullRequestsViewModel, repository: viewModel)
                }
            }
            // Fills the column so the line above stays at the top even when
            // the detail is only an empty-state message.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                // One line under the toolbar: an offer when there is one,
                // otherwise the branch's issue and any running timer. The
                // board is Jira already, so there it is the timer alone.
                if issueLink.offer != nil {
                    IssueLinkBanner(link: issueLink)
                } else {
                    IssueContextBar(link: issueLink, showsIssue: viewModel.sidebarMode != .kanban)
                }
            }
            .animation(.snappy, value: issueLink.offer)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
        }
        .task(id: BranchIdentity(repository: viewModel.repositoryURL, branch: viewModel.currentBranch)) {
            await issueLink.branchChanged()
        }
        .onChange(of: viewModel.branches) { _, _ in issueLink.branchesChanged() }
        .task {
            viewModel.openMostRecentRepositoryIfNeeded()
            issueLink.clockify.startWatchingRunning()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                // An agent may have added a worktree or changed files in one.
                await viewModel.loadWorktrees()
                await viewModel.backgroundFetch(minimumAge: AutoFetch.activationMinimumAge)
                if viewModel.selectedChangeID != nil {
                    await viewModel.loadDiff()
                }
                // A merge done in the browser shows up here.
                await issueLink.refreshPullRequest()
                // So does a timer started or stopped in Clockify.
                await issueLink.clockify.refreshRunning()
            }
        }
        .toolbar { toolbarContent }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .clone:
                CloneSheetView(viewModel: viewModel)
            case .merge:
                MergeSheetView(viewModel: viewModel)
            case .createPullRequest:
                CreatePullRequestSheetView(viewModel: viewModel)
            }
        }
        // The window keeps its title for the Window menu and Mission Control,
        // but the toolbar shows it as the repository button instead.
        .navigationTitle(windowTitle)
        .navigationSubtitle(windowSubtitle)
    }

    /// In a linked worktree the folder name is the tool's (`app--feat-x`); the
    /// repository it belongs to is the name that says where you are.
    private var windowTitle: String {
        if let current = viewModel.currentWorktree, !current.isMain,
           let main = viewModel.worktrees.first(where: \.isMain) {
            return main.url.lastPathComponent
        }
        return viewModel.repositoryURL?.lastPathComponent ?? "GitHalls"
    }

    private var windowSubtitle: String {
        guard let current = viewModel.currentWorktree, !current.isMain else { return "" }
        return "Worktree · \(current.url.lastPathComponent)"
    }

    private var modePicker: some View {
        Picker("Mode", selection: $viewModel.sidebarMode) {
            Text("Changes").tag(SidebarMode.changes)
            Text("History").tag(SidebarMode.history)
            Text("Kanban").tag(SidebarMode.kanban)
            Text("PRs").tag(SidebarMode.pullRequests)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(8)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Leading: where you are. The branch decides what every action to the
        // right of it does, so it reads before them rather than floating in the
        // middle of the window.
        //
        // No sidebar toggle of our own: `NavigationSplitView` puts one there
        // already, and it is the way back to the mode picker once Graph has
        // hidden the sidebar.
        ToolbarItem(placement: .navigation) {
            repositoryButton
                .reportingWidth(as: "repository", into: $fixedItemWidths)
        }

        ToolbarItem(placement: .navigation) {
            branchButton
                .reportingWidth(as: "branch", into: $fixedItemWidths)
        }

        ToolbarItem(placement: .navigation) {
            worktreeButton
                .reportingWidth(as: "worktree", into: $fixedItemWidths)
        }

        // Without a title the toolbar packs everything to the left; a centre
        // item brings back the flexible space that pushes the rest right.
        ToolbarItem(placement: .principal) {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
        .sharedBackgroundVisibility(.hidden)

        // Trailing, against the right edge: what you do, most-used first.
        ToolbarItem {
            SyncButton(viewModel: viewModel)
                .buttonStyle(.glassProminent)
                .disabled(viewModel.repositoryURL == nil)
                .reportingWidth(as: "sync", into: $fixedItemWidths)
        }

        ToolbarItemGroup {
            ForEach(inlineActions) { action in
                Button {
                    perform(action)
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                }
                .keyboardShortcut(action.shortcut)
                .help(action.help)
                .disabled(viewModel.repositoryURL == nil)
            }
        }

        // Always last, so it stays in the corner however many actions fold into it.
        ToolbarItem {
            repositoryMenu
        }
    }

    /// The actions that fit beside the fixed items; the rest live in the menu.
    private var inlineActions: [RepositoryToolbarAction] {
        // Measured on macOS 26: each item's glass padding and the gap after
        // it, the menu button, the least the centre space shrinks to, and a
        // margin, so the toolbar never folds items into its own » menu.
        let fixed = fixedItemWidths.values.filter { $0 > 0 }
        let chrome = CGFloat(fixed.count) * 22 + 48 + 64 + 8
        let room = detailWidth - fixed.reduce(0, +) - chrome
        return Array(RepositoryToolbarAction.allCases.prefix(RepositoryToolbarAction.visibleCount(in: room)))
    }

    private var overflowActions: [RepositoryToolbarAction] {
        Array(RepositoryToolbarAction.allCases.dropFirst(inlineActions.count))
    }

    private func perform(_ action: RepositoryToolbarAction) {
        switch action {
        case .merge:
            sheet = .merge
        case .pullRequest:
            sheet = .createPullRequest
        case .editor:
            if let url = viewModel.repositoryURL { Task { await QuickActions.openInEditor(url) } }
        case .terminal:
            if let url = viewModel.repositoryURL { QuickActions.openInTerminal(url) }
        case .finder:
            if let url = viewModel.repositoryURL { QuickActions.revealInFinder(url) }
        case .refresh:
            Task { await viewModel.refreshStatus() }
        }
    }

    /// Which repository the window shows, and the way to every other one you
    /// have added. Always there: with nothing open it is how you start.
    private var repositoryButton: some View {
        Button {
            viewModel.isShowingRepositorySwitcher = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                Text(windowTitle == "GitHalls" && viewModel.repositoryURL == nil ? "Repositories" : windowTitle)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help("Switch repository (⇧⌘O)")
        .popover(isPresented: $viewModel.isShowingRepositorySwitcher) {
            RepositorySwitcherView(viewModel: viewModel, onClone: { sheet = .clone }) {
                viewModel.isShowingRepositorySwitcher = false
            }
            .frame(width: 400)
        }
    }

    @ViewBuilder
    private var branchButton: some View {
        if viewModel.repositoryURL != nil {
            Button {
                showBranchSwitcher = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(viewModel.currentBranch ?? "Branch")
                        .lineLimit(1)
                }
                // The toolbar already wraps items in Liquid Glass; a fill of our
                // own shows up as a grey pill inside it.
                .padding(.horizontal, 10)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Switch branch")
            .popover(isPresented: $showBranchSwitcher) {
                BranchSwitcherView(viewModel: viewModel)
            }
        }
    }

    /// Only there while more than one branch is checked out: one worktree is
    /// just the repository.
    @ViewBuilder
    private var worktreeButton: some View {
        if viewModel.hasMultipleWorktrees {
            Button {
                showWorktreeSwitcher = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.stack.3d.up")
                    // The toolbar has no subtitle any more; this says you are
                    // in a linked worktree rather than the main checkout.
                    if let current = viewModel.currentWorktree, !current.isMain {
                        Text(current.url.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text("\(viewModel.openableWorktrees.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Worktrees: branches checked out side by side")
            .popover(isPresented: $showWorktreeSwitcher) {
                WorktreeSwitcherView(viewModel: viewModel) {
                    showWorktreeSwitcher = false
                }
            }
        }
    }

    /// Opening, closing, and everything that acts on the repository as a whole.
    ///
    /// Never disabled as a menu: "Open Repository…" is the one thing that has
    /// to work when no repository is open, so the items inside it that need one
    /// say so individually.
    private var repositoryMenu: some View {
        Menu {
            // Whatever the toolbar had no room for, on top.
            if !overflowActions.isEmpty {
                ForEach(overflowActions) { action in
                    Button {
                        perform(action)
                    } label: {
                        Label(action.title, systemImage: action.systemImage)
                    }
                    .keyboardShortcut(action.shortcut)
                    .disabled(viewModel.repositoryURL == nil)
                }
                Divider()
            }

            Button("Switch Repository…") {
                viewModel.isShowingRepositorySwitcher = true
            }
            Button("Add Repository…") {
                viewModel.pickRepository()
            }
            Button("Clone Repository…") {
                sheet = .clone
            }

            Divider()

            Button("Close Repository") {
                viewModel.closeRepository()
            }
            .disabled(viewModel.repositoryURL == nil)
        } label: {
            Label("Repository", systemImage: "ellipsis.circle")
        }
    }
}

private extension View {
    /// Keeps `widths[key]` at this view's width while it is on screen.
    func reportingWidth(as key: String, into widths: Binding<[String: CGFloat]>) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.wrappedValue[key] = $0 }
            .onDisappear { widths.wrappedValue[key] = nil }
    }
}

#Preview {
    ContentView(viewModel: RepositoryViewModel(), jiraViewModel: JiraViewModel(),
                pullRequestsViewModel: PullRequestsViewModel())
}
