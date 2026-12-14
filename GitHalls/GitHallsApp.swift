//
//  GitHallsApp.swift
//  GitHalls
//
//  Created by Lucas de Amorim on 26/08/26.
//

import SwiftUI

struct GitHallsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @State private var viewModel = RepositoryViewModel()

    /// Held here, not in ContentView: the issue windows are scenes of their own
    /// and need the same Jira state the board is showing.
    @State private var jiraViewModel = JiraViewModel()

    /// One for the app: Clockify runs one timer per user, and every issue
    /// window has to show the same one.
    @State private var clockifyViewModel = ClockifyViewModel()

    /// The timer, logging to Jira or Clockify, as Settings says.
    @State private var timeTracker: TimeTracker

    /// Where git and Jira meet: the branch's issue, pushes as comments, offers.
    @State private var issueLink: IssueLinkCoordinator

    /// Open pull requests across repositories, for the section and the widget.
    @State private var pullRequestsViewModel: PullRequestsViewModel

    /// Feeds the desktop widgets and answers their links.
    @State private var widgetPublisher: WidgetPublisher

    init() {
        let repository = RepositoryViewModel()
        let jira = JiraViewModel()
        let clockify = ClockifyViewModel()
        let tracker = TimeTracker(clockify: clockify, jira: JiraTimer())
        _viewModel = State(initialValue: repository)
        _jiraViewModel = State(initialValue: jira)
        _clockifyViewModel = State(initialValue: clockify)
        _timeTracker = State(initialValue: tracker)
        _issueLink = State(initialValue: IssueLinkCoordinator(jira: jira, repository: repository, tracker: tracker))
        let pullRequests = PullRequestsViewModel()
        _pullRequestsViewModel = State(initialValue: pullRequests)
        let widgets = WidgetPublisher(repository: repository, tracker: tracker, jira: jira, pullRequests: pullRequests)
        widgets.start()
        _widgetPublisher = State(initialValue: widgets)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel, jiraViewModel: jiraViewModel, pullRequestsViewModel: pullRequestsViewModel)
                .environment(issueLink)
        }
        // The title stays the window's name (Window menu, Mission Control);
        // the toolbar shows it as the repository button instead.
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            RepositoryCommands(viewModel: viewModel)
            WorktreeCommands(viewModel: viewModel)
        }

        // One window per issue: opening the same card twice brings its window
        // forward instead of stacking a twin.
        WindowGroup(id: "issue", for: JiraIssue.self) { $issue in
            if let issue {
                IssueWindowView(
                    issue: issue,
                    jiraViewModel: jiraViewModel,
                    repositoryViewModel: viewModel,
                    tracker: timeTracker
                )
                .environment(issueLink)
            }
        }
        Settings {
            TabView {
                GeneralSettingsView()
                    .tabItem { Label("General", systemImage: "gearshape") }
                GitIdentitiesSettingsView()
                    .tabItem { Label("Git Identities", systemImage: "person.2") }
                JiraSettingsView(timer: timeTracker.jira)
                    .tabItem { Label("Jira", systemImage: "checklist") }
                ClockifySettingsView(clockify: clockifyViewModel, tracker: timeTracker)
                    .tabItem { Label("Clockify", systemImage: "timer") }
                CodeSettingsView()
                    .tabItem { Label("Code", systemImage: "chevron.left.forwardslash.chevron.right") }
                EditorSettingsView()
                    .tabItem { Label("Editors", systemImage: "terminal") }
            }
        }
        MenuBarExtra {
            MenuBarPanelView(viewModel: viewModel, tracker: timeTracker)
        } label: {
            MenuBarLabelView(viewModel: viewModel, tracker: timeTracker)
        }
        .menuBarExtraStyle(.window)
    }
}
