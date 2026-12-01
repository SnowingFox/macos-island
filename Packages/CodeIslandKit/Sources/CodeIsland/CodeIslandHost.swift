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
