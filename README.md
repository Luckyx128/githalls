# GitHalls

A native macOS git client, built from scratch with SwiftUI. List changed
files, review colored diffs with syntax highlighting, stage and commit,
browse history, manage branches, sync with a remote, merge with a clear
visual of which branch actually changes, and jump straight from a Jira
card to a new branch — all without leaving a native Mac window.

No Electron, no bundled runtime. Every git operation shells out to the
`git` binary already installed on your Mac, the same way the Terminal
would. The only third-party dependency is [Highlightr](https://github.com/raspu/Highlightr),
which powers diff syntax highlighting.

Built with native SwiftUI + the Observation framework. macOS 26+.

## Features

- **Changes** — lists everything `git status` sees (modified, added,
  deleted, renamed, copied, untracked, unmerged), with per-file and
  select-all staging, a commit form (summary + description), and
  discard-changes with a confirmation dialog before anything destructive
  happens.
- **Diff view** — colored addition/deletion/context lines, a friendly
  hunk-header label instead of raw `@@ ... @@` syntax, an old/new line
  number gutter with a `+`/`-` marker, and real per-language syntax
  highlighting (Highlightr / highlight.js, language inferred from the file
  extension, light and dark themes). The diff is a native text view:
  select and copy code with `⌘C` (line numbers stay out of the
  clipboard), find with `⌘F`, or right-click to copy the whole diff.
  Handles binary files, merge-commit diffs, and files without a trailing
  newline without corrupting the view.
- **History** — full commit log with author, relative date, and short
  hash. Selecting a commit shows every file it touched, each in its own
  collapsible diff section.
- **Branches** — list, switch, and create branches from a popover, with
  the current branch always visible in the toolbar.
- **Worktrees** — when several branches are checked out side by side
  (`git worktree`, Maestri floors), a toolbar button lists each one with
  its changed-file and push/pull counts; picking one shows its changes and
  history in the same window. A *Worktree* menu steps through them with
  `⌃⌘]` / `⌃⌘[` or jumps with `⌃⌘1…9`, the branch switcher marks branches
  already checked out elsewhere and opens their worktree, and each
  worktree keeps its own unfinished commit message.
- **Sync** — a single toolbar button that adapts to what's needed:
  *Push (N)* when you have unpushed commits, *Pull (N)* when the remote is
  ahead, *Publish Branch* for a branch that's never been pushed, or
  *Up to date*. Fetches automatically whenever the app regains focus.
- **Merge** — a dedicated sheet that names both branches explicitly and
  states plainly which one is about to change, instead of assuming you
  remember that a merge always updates the branch you're currently on.
- **Recent repositories** — the last opened repository reopens
  automatically on launch; a short list of recents lets you jump between
  repos without the Finder picker every time.
- **Jira integration** — connect a Jira Cloud account (site, email, API
  token, stored in the Keychain), browse issues assigned to you grouped
  by status in a Kanban-style sidebar, and create a branch from a
  selected card with one click — the branch name is auto-suggested from
  the issue key and summary, and editable before you commit to it.
- **Time tracking** — a timer per issue (issue window, the bar under the
  toolbar, the menu bar and the widget); Stop logs the time on the Jira
  issue as a worklog, to the nearest minute. Settings › Clockify can add
  the same stretch to Clockify too, or move the timer back to Clockify.
- **Pull Requests section** — the PRs tab lists every open pull request
  waiting for your review and every one of yours, across repositories and
  `gh` accounts, with branches, review state, checks and line counts;
  filter by text or by repository, and open one on GitHub or its
  repository in GitHalls.
- **Desktop widgets** — *Timer* (small, medium) shows the running
  timer with a Stop button and the time logged today; *Repositories*
  (small, medium, large) shows branch, changed files and push/pull counts
  of the repositories opened last, and a click opens one in GitHalls;
  *Pull Requests* (small, medium, large) lists the open PRs waiting for
  your review and your own, with review state and checks, for every
  account logged in to `gh`; a row opens its PR on GitHub and the rest of
  the widget opens the PRs section in GitHalls; *Jira
  Issues* (small, medium, large) lists your issues in the active sprint,
  in progress first, with the days left and how many are done (outside a
  sprint, your open assigned issues), with the ones in progress
  highlighted, and a click opens one in Jira. The
  widgets only read what the app writes to their App Group, so they stay
  current while GitHalls runs (it lives in the menu bar).

## Build & run

```bash
open GitHalls.xcodeproj   # then Cmd+R in Xcode
```

or from the command line:

```bash
xcodebuild -project GitHalls.xcodeproj -scheme GitHalls -configuration Release build
```

To build a Release and install it into `/Applications` (quits the running
app first, then reopens it; pass `--no-open` to skip that):

```bash
scripts/install.sh
```

It also puts a `githalls` command in `~/.local/bin`, which uses the Jira and
Clockify accounts connected in the app:

```bash
githalls jira worklogs 2026-12-08 2026-12-12  # your logged time
githalls jira import week.json              # shows what would be logged
githalls jira import week.json --send       # logs it on each issue
githalls clockify status
githalls clockify import week.json          # shows what would be logged
githalls clockify import week.json --send   # logs it
```

Run the test suite (parsers and the Jira branch-name helper are covered
with `Swift Testing`):

```bash
xcodebuild -project GitHalls.xcodeproj -scheme GitHalls -configuration Debug test -destination 'platform=macOS'
```

The app is unsandboxed (`ENABLE_APP_SANDBOX = NO`) — this is required to
spawn `git` as a subprocess, and it's the same tradeoff GitHub Desktop,
Fork, and Tower make. It means GitHalls isn't distributed through the Mac
App Store, only as a direct download.

The widget extension is sandboxed and shares an App Group
(`<team>.luckxy.tech.GitHalls`) with the app, so both targets are signed
with an *Apple Development* identity of team `SZP36H8YNG` (manual signing,
no provisioning profile needed). To build with another team, change
`DEVELOPMENT_TEAM` on the `GitHalls` and `GitHallsWidget` targets.

## Architecture

```
GitHalls/
├─ GitHallsApp.swift        Two Scenes: the main window and a Settings window (Jira connection)
├─ ContentView.swift        NavigationSplitView: sidebar mode picker + detail pane per mode
├─ GIt/                     Everything that talks to git — no SwiftUI in this folder
│  ├─ GitService.swift      actor wrapping Process; every git subcommand is a typed method
│  ├─ StatusParser.swift    `git status --porcelain=v1` → [FileChange]
│  ├─ DiffParser.swift      unified diff text → [DiffLine], with graceful handling of
│  │                        binary/merge/no-trailing-newline edge cases
│  ├─ CommitLogParser.swift `git log` (control-character delimited) → [Commit]
│  ├─ BranchParser.swift    `git branch --list` → [Branch]
│  └─ FileChange.swift, FileDiff.swift, Commit.swift, GitError.swift, Branch.swift
├─ Jira/                    Jira Cloud client — myself()/search(jql:), Keychain-backed credentials
├─ Repository/
│  ├─ RepositoryViewModel.swift   @Observable @MainActor — owns repo state, orchestrates GitService
│  ├─ JiraViewModel.swift         separate @Observable — Jira state, doesn't know about git
│  └─ RecentRepositoriesStore.swift
└─ Views/                   One SwiftUI view per concern: ChangesSidebarView, DiffView,
                             HistorySidebarView, CommitDetailView, BranchSwitcherView,
                             MergeSheetView, SyncButton, KanbanSidebarView, IssueDetailView,
                             JiraSettingsView
   └─ DiffTextView/         NSTextView-backed diff renderer — highlighting, gutter,
                             selection/copy/find (DiffHighlightMapper, DiffSyntaxHighlighter, …)
```

Key pieces:

- `GitService` is a Swift `actor` that wraps `Process`. Every method drains
  stdout, stderr, and the exit status concurrently via `async let` — reading
  them sequentially would deadlock on any output larger than the pipe's
  OS buffer (~64KB), a classic bug in hand-rolled `Process` wrappers.
- Every screen follows the same rhythm: a parser turns raw git text into a
  typed model, a view model orchestrates `GitService` calls and holds
  UI state, and a view renders it. Async loads triggered by a changing
  selection (a different file, commit, or repository) are guarded with a
  "is this still the most recent request?" token, so a slow response for a
  selection you've since moved away from can't silently overwrite what's
  on screen.
- `RepositoryViewModel` and `JiraViewModel` are deliberately separate —
  Jira is not git, and `RepositoryViewModel` already owns enough (status,
  diff, staging, commits, branches, sync, merge). The only place the two
  meet is `IssueDetailView`, which holds both and calls
  `repositoryViewModel.createBranch(named:)` directly when you click
  "Create Branch."

## Known limitations

- Single repository open at a time — no multi-repo/workspace view yet.
- No merge-conflict resolution UI. A conflicted merge surfaces git's error
  and leaves the conflicting files marked in Changes; resolving them still
  means editing the file outside GitHalls, then staging and committing
  through the app as usual.
- The Jira integration is JQL-driven, not a true multi-column board yet —
  issues are grouped by status in a single sidebar list.
- No stash, tags, or remote-branch management beyond fetch/pull/push yet.

## Contributing

Issues and pull requests are welcome. A few things that keep the project
consistent:

- **Minimal dependencies.** Currently only [Highlightr](https://github.com/raspu/Highlightr)
  (diff syntax highlighting). Everything else shells out to the `git` CLI
  or uses `URLSession`/`Foundation`/`Security` directly. Keep it that way
  unless there's a strong reason not to.
- **One type per file**, grouped by concern (`GIt/`, `Jira/`, `Repository/`,
  `Views/`) — a parser, a model, a service method all live where the
  existing ones of their kind live.
- **Before opening a PR**, run a clean build and the test suite locally
  (commands above) — there's no CI pipeline yet, so a green build on your
  machine is the only signal until there is one.
- New git-layer code should be paired with a console-verifiable path
  (print the parsed result against real `git` output) before it's wired
  into a view — it's the fastest way to catch a parsing edge case before
  it becomes a UI bug.

## License

MIT — see [LICENSE](LICENSE).
