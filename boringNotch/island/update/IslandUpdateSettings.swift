//
//  IslandUpdateSettings.swift
//  boringNotch
//
//  island: Settings → Updates, and the menu-bar item, for git-based updates.
//

import SwiftUI

struct IslandUpdateSettings: View {
    @ObservedObject private var updater = IslandUpdater.shared

    var body: some View {
        Form {
            Section {
                row("Version", Bundle.main.releaseVersionNumber ?? "unknown")
                row("Commit", updater.build.shortCommit)
                row("Branch", updater.build.branch ?? "detached")
                if let date = updater.build.buildDate {
                    row("Built", date.formatted(date: .abbreviated, time: .shortened))
                }
                row("Source", updater.build.sourceRoot ?? "unknown")
            } header: {
                Text("This build")
            }

            Section {
                HStack {
                    statusText
                    Spacer()
                    if updater.status == .checking || updater.status == .updating {
                        ProgressView().controlSize(.small)
                    }
                }
                if case let .available(_, subjects) = updater.status, !subjects.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(subjects.enumerated()), id: \.offset) { _, subject in
                            Text("• " + subject)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                HStack {
                    Button("Check Now") { updater.check() }
                        .disabled(updater.status == .checking || updater.status == .updating)
                    Button("Update Now") { updater.update() }
                        .disabled(!updater.canUpdate || updater.status == .updating)
                    Spacer()
                    Button("Show Log") { updater.revealLog() }
                }
                Picker("Check for updates", selection: $updater.intervalMinutes) {
                    ForEach(IslandUpdater.intervalChoices, id: \.self) { minutes in
                        Text(Self.label(minutes)).tag(minutes)
                    }
                }
                if let last = updater.lastCheck {
                    row("Last check", last.formatted(date: .omitted, time: .shortened))
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Island updates from its git clone: it fast-forwards the branch it was built from, rebuilds with Xcode, and relaunches. From a terminal: ./island update")
                    .foregroundStyle(.secondary)
            }

            Section {
                if updater.history.isEmpty {
                    Text("No updates yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(updater.history) { record in
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: record.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(record.ok ? .green : .red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Self.describe(record))
                                if let error = record.error {
                                    Text(error).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let date = record.date {
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("History")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Updates")
        .onAppear {
            updater.loadHistory()
            if updater.lastCheck.map({ Date().timeIntervalSince($0) > 60 }) ?? true {
                updater.check()
            }
        }
    }

    @ViewBuilder private var statusText: some View {
        switch updater.status {
        case .idle: Text("Not checked yet").foregroundStyle(.secondary)
        case .checking: Text("Checking…")
        case .upToDate: Text("Island is up to date")
        case let .available(count, _): Text("\(count) new commit\(count == 1 ? "" : "s") available").bold()
        case .updating: Text("Updating… Island will restart when the build is done.")
        case let .failed(message): Text(message).foregroundStyle(.red)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
        }
    }

    static func label(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "Never"
        case 60: return "Every hour"
        case let m where m % 60 == 0: return "Every \(m / 60) hours"
        default: return "Every \(minutes) minutes"
        }
    }

    static func describe(_ r: IslandUpdateRecord) -> String {
        switch r.kind {
        case "setup": return "Installed \(r.to ?? "") on \(r.branch ?? "")"
        default:
            let commits = r.commits.map { " · \($0) commit\($0 == 1 ? "" : "s")" } ?? ""
            return "\(r.ok ? "Updated" : "Update failed") \(r.from ?? "?") → \(r.to ?? "?")\(commits)"
        }
    }
}

/// The menu-bar item that replaced Sparkle's "Check for Updates…".
struct IslandUpdateMenuItem: View {
    @ObservedObject private var updater = IslandUpdater.shared

    var body: some View {
        switch updater.status {
        case let .available(count, _):
            Button("Update Island (\(count) new commit\(count == 1 ? "" : "s"))…") { updater.update() }
                .disabled(!updater.canUpdate)
        case .updating:
            Button("Updating Island…") {}.disabled(true)
        case .checking:
            Button("Checking for Updates…") {}.disabled(true)
        default:
            Button("Check for Updates…") {
                updater.check()
                SettingsWindowController.shared.showWindow()
                // The settings view may be created by showWindow(); post after it.
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .islandOpenSettingsTab, object: "Updates")
                }
            }
        }
    }
}

extension Notification.Name {
    /// Object: the settings pane to show, e.g. "Updates".
    static let islandOpenSettingsTab = Notification.Name("island.openSettingsTab")
}
