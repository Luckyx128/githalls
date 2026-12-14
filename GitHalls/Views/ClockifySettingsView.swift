//
//  ClockifySettingsView.swift
//  GitHalls
//

import SwiftUI

struct ClockifySettingsView: View {
    @Bindable var clockify: ClockifyViewModel
    @Bindable var tracker: TimeTracker

    @State private var apiKey = ""
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var isTesting = false

    var body: some View {
        Form {
            Section {
                Toggle("Log time in Clockify instead of Jira", isOn: $tracker.usesClockify)
                Toggle("Also log Jira time in Clockify", isOn: $tracker.alsoClockify)
                    .disabled(tracker.usesClockify)
            } header: {
                Text("Time Tracking")
            } footer: {
                Text(tracker.usesClockify
                     ? "The timer runs in Clockify, as before, and Jira gets nothing."
                     : tracker.alsoClockify
                        ? "Stopping the timer logs the time on the Jira issue, in its Time tracking, and adds the same stretch to Clockify, named after the issue."
                        : "Stopping the timer logs the time on the Jira issue, in its Time tracking. Clockify gets nothing.")
                    .foregroundStyle(.secondary)
            }

            Section("Clockify Connection") {
                SecureField("API Key", text: $apiKey, prompt: Text(ClockifyCredentialsStore.isConfigured ? "•••••••• (unchanged)" : ""))
                Link("Get your API key in Clockify › Preferences › Advanced",
                     destination: URL(string: "https://app.clockify.me/manage-api-keys")!)
                    .font(.callout)
            }

            if clockify.workspaces.count > 1 {
                Section("Default Workspace") {
                    Picker("Workspace", selection: Binding(
                        get: { clockify.workspaceID ?? "" },
                        set: { id in Task { await clockify.selectWorkspace(id) } }
                    )) {
                        ForEach(clockify.workspaces) { Text($0.name).tag($0.id) }
                    }
                }
            }

            ClockifyPendingSection(clockify: clockify)

            HStack {
                Button {
                    Task { await testAndSave() }
                } label: {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Test Connection")
                    }
                }
                .disabled(isTesting || (apiKey.isEmpty && !ClockifyCredentialsStore.isConfigured))

                if ClockifyCredentialsStore.isConfigured {
                    Button("Disconnect", role: .destructive) {
                        ClockifyCredentialsStore.forget()
                        clockify.reset()
                        statusMessage = "Disconnected."
                        statusIsError = false
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.callout)
                        .foregroundStyle(statusIsError ? .red : .secondary)
                }
            }
        }
        .padding(20)
        .frame(width: SettingsLayout.width)
        .frame(minHeight: SettingsLayout.minHeight)
        .task {
            await clockify.load()
            clockify.refreshPending()
        }
    }

    private func testAndSave() async {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKey = key.isEmpty ? ClockifyCredentialsStore.apiKey : key
        guard let effectiveKey, !effectiveKey.isEmpty else {
            statusMessage = "API key required."
            statusIsError = true
            return
        }

        isTesting = true
        defer { isTesting = false }

        do {
            let user = try await ClockifyClient(apiKey: effectiveKey, budget: .shared).user()
            try ClockifyCredentialsStore.save(apiKey: effectiveKey)
            // A fresh look: projects or tags may have changed in Clockify.
            clockify.forgetCatalog()
            clockify.reset()
            await clockify.load()
            statusMessage = "Connected as \(user.name)."
            statusIsError = false
            apiKey = ""
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }
}

/// The hour's requests, and the writes that wait for them. Clockify's free
/// plan takes 30 requests an hour; what did not fit goes later, from here.
struct ClockifyPendingSection: View {
    @Bindable var clockify: ClockifyViewModel

    var body: some View {
        Section {
            if let left = clockify.requestsLeft {
                LabeledContent("Requests left this hour", value: "\(left) of \(ClockifyBudget.hourlyLimit)")
            }

            if clockify.pending.isEmpty {
                Text("Nothing is waiting to be sent.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(clockify.pending) { write in row(write) }

                Button("Send Now") { Task { await clockify.sendPending() } }
                    .disabled(!clockify.pending.contains { !$0.rejected })
            }
        } header: {
            Text("Waiting for Clockify")
        } footer: {
            Text("Time Clockify could not take yet is kept here and sent on its own when the hourly limit allows.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ write: ClockifyPendingWrite) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: write.rejected ? "exclamationmark.triangle.fill" : "clock")
                .foregroundStyle(write.rejected ? .red : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(write.summary).lineLimit(2)
                Text(detail(write))
                    .font(.caption)
                    .foregroundStyle(write.rejected ? .red : .secondary)
                    .lineLimit(2)
            }
            Spacer()
            if write.rejected {
                Button("Retry") { Task { await clockify.retryPending(write) } }
            }
            Button("Discard", role: .destructive) { clockify.discardPending(write) }
                .help("Let this entry go; its time is not logged")
        }
    }

    private func detail(_ write: ClockifyPendingWrite) -> String {
        let day: String
        switch write.action {
        case .add(let entry): day = entry.start.formatted(date: .abbreviated, time: .shortened)
        case .stop(let end): day = end.formatted(date: .abbreviated, time: .shortened)
        }
        guard let error = write.lastError else { return day }
        return write.rejected ? "\(day) · Clockify refused it: \(error)" : "\(day) · \(error)"
    }
}
