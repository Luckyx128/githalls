//
//  RepositorySwitcherView.swift
//  GitHalls
//

import SwiftUI

/// Every repository you have added, searchable, most recently opened first.
/// Type to filter, ↑↓ to move, Return to open.
struct RepositorySwitcherView: View {
    @Bindable var viewModel: RepositoryViewModel
    /// Shows a Clone button when the host can present the clone sheet.
    var onClone: (() -> Void)?
    /// Called after a repository was opened or a dialog was started, so a
    /// popover can close itself.
    var onDone: () -> Void = {}
    /// A popover caps the list; the sidebar lets it take the whole column.
    var maxListHeight: CGFloat = 380

    @State private var query = ""
    @State private var highlighted: URL?
    @FocusState private var searchFocused: Bool

    private var matches: [URL] {
        let terms = query.lowercased().split(separator: " ")
        guard !terms.isEmpty else { return viewModel.savedRepositoryURLs }
        return viewModel.savedRepositoryURLs.filter { url in
            let haystack = url.path.lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchField
                .padding(10)

            Divider()

            if viewModel.savedRepositoryURLs.isEmpty {
                ContentUnavailableView(
                    "No Repositories Yet",
                    systemImage: "folder.badge.plus",
                    description: Text("Add a repository folder and it stays here until you remove it.")
                )
                .frame(maxWidth: .infinity, minHeight: 160)
            } else if matches.isEmpty {
                ContentUnavailableView.search(text: query)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                list
            }

            Divider()

            footer
        }
        .onAppear {
            highlighted = matches.first
            searchFocused = true
        }
        .onChange(of: query) { _, _ in
            highlighted = matches.first
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search repositories", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let highlighted { open(highlighted) }
                }
                .onKeyPress(.downArrow) { moveHighlight(1); return .handled }
                .onKeyPress(.upArrow) { moveHighlight(-1); return .handled }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help("Clear search")
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(matches, id: \.self) { url in
                        row(url)
                            .id(url)
                    }
                }
                .padding(6)
            }
            .frame(minHeight: 120, maxHeight: maxListHeight)
            .onChange(of: highlighted) { _, url in
                if let url { proxy.scrollTo(url) }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                onDone()
                viewModel.pickRepository()
            } label: {
                Label("Add Repository…", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .pointerStyle(.link)
            .help("Add one or more folders to this list (⌘O)")

            if let onClone {
                Button {
                    onDone()
                    onClone()
                } label: {
                    Label("Clone…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderless)
                .pointerStyle(.link)
            }

            Spacer()

            Text("\(viewModel.savedRepositoryURLs.count) saved")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Rows

    @ViewBuilder
    private func row(_ url: URL) -> some View {
        let exists = FileManager.default.fileExists(atPath: url.path)
        let current = isCurrent(url)

        Button {
            open(url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: exists ? "folder" : "folder.badge.questionmark")
                    .foregroundStyle(exists ? Color.secondary : Color.orange)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent)
                        .fontWeight(current ? .semibold : .regular)
                        .lineLimit(1)
                    Text(exists ? Self.parentPath(of: url) : "Folder is gone")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                Spacer(minLength: 8)

                Image(systemName: "checkmark")
                    .foregroundStyle(.secondary)
                    .opacity(current ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(highlighted == url ? Color.accentColor.opacity(0.18) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { if $0 { highlighted = url } }
        .help(url.path)
        .disabled(!exists)
        .contextMenu {
            if exists {
                Button("Reveal in Finder") { QuickActions.revealInFinder(url) }
                Button("Open in Terminal") { QuickActions.openInTerminal(url) }
                Button("Open in Editor") { Task { await QuickActions.openInEditor(url) } }
                Divider()
            }
            Button("Copy Path") { QuickActions.copyToClipboard(url.path) }
            Divider()
            Button("Remove from List", role: .destructive) {
                viewModel.forgetRepository(url)
            }
        }
    }

    /// The open folder, or the repository a linked worktree belongs to.
    private func isCurrent(_ url: URL) -> Bool {
        guard let open = viewModel.repositoryURL else { return false }
        let path = Worktree.canonicalPath(url)
        if Worktree.canonicalPath(open) == path { return true }
        return viewModel.worktrees.first(where: \.isMain).map { Worktree.canonicalPath($0.url) == path } ?? false
    }

    /// Where the folder lives: `~/Developer`, or `~` for one right in the home folder.
    static func parentPath(of url: URL) -> String {
        let parent = url.deletingLastPathComponent()
        let home = FileManager.default.homeDirectoryForCurrentUser
        if Worktree.canonicalPath(parent) == Worktree.canonicalPath(home) { return "~" }
        return WorktreeSwitcherView.displayPath(parent)
    }

    private func moveHighlight(_ step: Int) {
        let list = matches.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !list.isEmpty else { return }
        let index = highlighted.flatMap { list.firstIndex(of: $0) } ?? (step > 0 ? -1 : 0)
        highlighted = list[(index + step + list.count) % list.count]
    }

    private func open(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // From a linked worktree, picking its repository goes back to the main checkout.
        if viewModel.repositoryURL.map(Worktree.canonicalPath) != Worktree.canonicalPath(url) {
            viewModel.open(url)
        }
        onDone()
    }
}
