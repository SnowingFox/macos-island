import AppKit
import SwiftUI

/// island: a tab the host app adds to CodeIsland's expanded panel, next to the
/// agent session list.
public struct IslandHostTab: Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String
    /// Pixel-art icon rows (`X` filled, `.` empty, ideally 11×11) for the
    /// header's tab strip. Nil: the built-in icon for this id, if any, else
    /// `systemImage`.
    public let pixelIcon: [String]?
    public let content: () -> AnyView

    public init(
        id: String, title: String, systemImage: String, pixelIcon: [String]? = nil,
        content: @escaping () -> AnyView
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.pixelIcon = pixelIcon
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
        installLiveScrollHold()
    }

    /// island: mascots hold still while the session list is being scrolled,
    /// so a tick doesn't redraw visible cards under a moving scroll.
    private static var liveScrollObservers: [NSObjectProtocol] = []
    private static func installLiveScrollHold() {
        let center = NotificationCenter.default
        liveScrollObservers = [
            center.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard isPanelScrollView(note.object) else { return }
                    FrameTicker.shared.hold(for: 30)
                    SessionListLiveScroll.isActive = true
                }
            },
            center.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard isPanelScrollView(note.object) else { return }
                    FrameTicker.shared.releaseHold()
                    SessionListLiveScroll.isActive = false
                }
            },
        ]
    }

    /// island: the scrolled view comes in as the scroll view itself or its
    /// clip/document view depending on the AppKit path; any descendant of the
    /// panel's hosting view counts.
    private static func isPanelScrollView(_ object: Any?) -> Bool {
        guard let view = object as? NSView, let host = panelHostView else { return false }
        return view.isDescendant(of: host)
    }

    /// island: benchmark hook. Posting the distributed notification
    /// "island.perf.toggle" opens / closes the session list with the same
    /// animations a hover uses, so open performance can be measured without
    /// driving the mouse. Inert unless something posts it.
    private static var perfObserver: NSObjectProtocol?
    private static var perfDumpObserver: NSObjectProtocol?
    private static var perfDumpStart = Date()
    private static var perfEqualityObserver: NSObjectProtocol?
    private static var perfScrollObserver: NSObjectProtocol?

    /// island: the panel's hosting view (PanelWindowController sets it).
    static weak var panelHostView: NSView?

    /// island: keeps App Nap and timer coalescing off while the panel is open.
    private static var panelActivity: NSObjectProtocol?
    static func setPanelOpenActivity(_ open: Bool) {
        if open, panelActivity == nil {
            panelActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical], reason: "Island panel open")
        } else if !open, let activity = panelActivity {
            ProcessInfo.processInfo.endActivity(activity)
            panelActivity = nil
        }
    }
    private static var perfScrollTimer: Timer?

    /// The scroll view holding the most content beyond its own height.
    private static func listScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var best: NSScrollView?
        var bestOverflow: CGFloat = 0
        var stack: [NSView] = [view]
        while let v = stack.popLast() {
            if let sv = v as? NSScrollView, let doc = sv.documentView {
                let overflow = doc.frame.height - sv.contentView.bounds.height
                if overflow > bestOverflow { best = sv; bestOverflow = overflow }
            }
            stack.append(contentsOf: v.subviews)
        }
        return best
    }

    private static func runPerfScroll() {
        guard let sv = listScrollView(in: panelHostView),
              let doc = sv.documentView else { return }
        let clip = sv.contentView
        let maxY = max(0, doc.frame.height - clip.bounds.height)
        let step: CGFloat = 8
        var y = clip.bounds.origin.y
        var down = true
        var ticks = 0
        perfScrollTimer?.invalidate()
        perfScrollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { timer in
            MainActor.assumeIsolated {
                ticks += 1
                y += down ? step : -step
                if y >= maxY { y = maxY; down = false }
                if y <= 0 { y = 0; down = true }
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
                sv.reflectScrolledClipView(clip)
                if ticks >= 240 { timer.invalidate() }
            }
        }
    }
    private static func installPerfToggle(_ appState: AppState) {
        perfEqualityObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("island.perf.equality"), object: nil, queue: .main
        ) { note in
            MainActor.assumeIsolated {
                IslandPerfCounters.cardEqualityEnabled = (note.object as? String) != "off"
            }
        }
        // "island.perf.scroll": scroll the open session list down and back
        // up over ~2 s, in wheel-sized steps at 120 Hz, the way a trackpad
        // scroll arrives (each step on the main thread).
        perfScrollObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("island.perf.scroll"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { runPerfScroll() }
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
