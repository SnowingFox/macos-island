import AppKit
import SwiftUI

/// island: a tab the host app adds to CodeIsland's expanded panel, next to the
/// agent session list.
public struct IslandHostTab: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let content: () -> AnyView

    public init(id: String, title: String, systemImage: String, content: @escaping () -> AnyView) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }
}

/// island: entry points for running CodeIsland inside the host app, in place of
/// CodeIsland's own `@main` app and application delegate.
@MainActor
public enum CodeIslandHost {
    private static var controller: AppDelegate?

    /// Tabs the host shows in the expanded panel. Set before `start()`.
    public static var hostTabs: [IslandHostTab] = []

    /// Starts the hook server, installs hooks and shows the notch panel.
    /// Call from the host's `applicationDidFinishLaunching`.
    public static func start() {
        guard controller == nil else { return }
        let c = AppDelegate()
        controller = c
        AppDelegate.current = c
        c.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        installPerfToggle(c.appState)
    }

    /// island: benchmark hook. Posting the distributed notification
    /// "island.perf.toggle" opens / closes the session list with the same
    /// animations a hover uses, so open performance can be measured without
    /// driving the mouse. Inert unless something posts it.
    private static var perfObserver: NSObjectProtocol?
    private static var perfDumpObserver: NSObjectProtocol?
    private static var perfDumpStart = Date()
    private static var perfEqualityObserver: NSObjectProtocol?
    private static func installPerfToggle(_ appState: AppState) {
        perfEqualityObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("island.perf.equality"), object: nil, queue: .main
        ) { note in
            MainActor.assumeIsolated {
                IslandPerfCounters.cardEqualityEnabled = (note.object as? String) != "off"
            }
        }
        // "island.perf.dump": append the body counters since the last dump
        // to /tmp/island-perf-counters.txt and reset them.
        perfDumpObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("island.perf.dump"), object: nil, queue: .main
        ) { note in
            MainActor.assumeIsolated {
                let secs = Date().timeIntervalSince(perfDumpStart)
                let line = String(
                    format: "%@ secs=%.1f cardBodies=%d listBodies=%d sessions=%d surface=%@\n",
                    (note.object as? String) ?? "-", secs,
                    IslandPerfCounters.cardBodies, IslandPerfCounters.listBodies,
                    appState.sessions.count, String(describing: appState.surface)
                )
                IslandPerfCounters.cardBodies = 0
                IslandPerfCounters.listBodies = 0
                perfDumpStart = Date()
                let url = URL(fileURLWithPath: "/tmp/island-perf-counters.txt")
                if let h = try? FileHandle(forWritingTo: url) {
                    h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
                } else {
                    try? Data(line.utf8).write(to: url)
                }
            }
        }
        perfObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("island.perf.toggle"), object: nil, queue: .main
        ) { [weak appState] note in
            MainActor.assumeIsolated {
                guard let appState else { return }
                if appState.surface == .collapsed {
                    // "single" in the notification's object: one session's card
                    // (the completion-card layout) instead of the whole list.
                    let single = (note.object as? String) == "single"
                    let first = appState.sessionListOrder().first
                    withAnimation(NotchAnimation.open) {
                        if single, let first {
                            appState.surface = .completionCard(sessionId: first)
                        } else {
                            appState.surface = .sessionList
                        }
                    }
                } else {
                    withAnimation(NotchAnimation.close) { appState.surface = .collapsed }
                }
            }
        }
    }

    /// Saves sessions and stops the hook server. Call from `applicationWillTerminate`.
    public static func stop() {
        controller?.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    }

    /// Opens CodeIsland's settings window.
    public static func showSettings() {
        SettingsWindowController.shared.show()
    }

    /// What CodeIsland does when the app is reopened from Finder or the Dock.
    public static func handleReopen() {
        SettingsWindowController.shared.show()
    }
}
