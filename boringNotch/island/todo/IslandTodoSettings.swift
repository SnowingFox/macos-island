//
//  IslandTodoSettings.swift
//  Island
//
//  Settings → Todo: where todos come from, and lark-cli.
//

import Defaults
import SwiftUI

struct IslandTodoSettings: View {
    @ObservedObject private var store = IslandTodoStore.shared
    @Default(.islandTodoSource) private var source
    @Default(.islandLarkCLIPath) private var cliPath
    @State private var testing = false
    @State private var testResult: String?
    @State private var resolvedPath: String?

    var body: some View {
        Form {
            Section {
                Picker("Show todos from", selection: $source) {
                    ForEach(IslandTodoSourceSetting.allCases) { option in
                        Text(option.label).tag(option.rawValue)
                    }
                }
            } header: {
                Text("Source")
            } footer: {
                Text("Auto lists your Lark tasks (assigned to you) next to local todos when lark-cli is installed and signed in, and new todos go to Lark unless you pick LOCAL in the tab. Without lark-cli everything stays local.")
                    .foregroundStyle(.secondary)
            }

            Section {
                TextField("lark-cli path", text: $cliPath, prompt: Text(resolvedPath ?? "Found through your login shell"))
                    .onSubmit { store.settingsChanged() }
                HStack {
                    Button(testing ? "Testing…" : "Test connection") { test() }
                        .disabled(testing || source == IslandTodoSourceSetting.local.rawValue)
                    if let testResult {
                        Text(testResult)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            } header: {
                Text("lark-cli")
            } footer: {
                Text("Island runs your own lark-cli for Lark tasks (`lark-cli task +get-my-tasks`, `+create`, `+complete`, `+reopen`) and sends nothing anywhere else. Sign in with `lark-cli auth login`.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Todo")
        .onChange(of: source) { _, _ in store.settingsChanged() }
        .task { resolvedPath = await IslandLarkCLI.resolve()?.path }
    }

    private func test() {
        testing = true
        testResult = nil
        store.settingsChanged()
        Task {
            let resolved = await IslandLarkCLI.resolve()
            resolvedPath = resolved?.path
            if resolved == nil {
                testResult = "lark-cli not found."
            } else if await store.ensureSignedIn(force: true) {
                await store.refresh(force: true)
                if let error = store.callError {
                    testResult = error.message
                } else {
                    testResult = "Connected. \(store.larkTasks.count) open task(s)."
                }
            } else if case .unavailable(let failure) = store.larkState {
                testResult = failure.message
            }
            testing = false
        }
    }
}
