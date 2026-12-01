import AppKit

/// island: bundle ids of the running apps, kept up to date from NSWorkspace's
/// launch / terminate notifications. Reading
/// `NSWorkspace.runningApplications` and each entry's `bundleIdentifier`
/// asks Launch Services once per app (about 120 lookups on a busy Mac), and
/// periodic checks did that every few seconds.
@MainActor
enum RunningApps {
    private static var ids: Set<String>?
    private static var observers: [NSObjectProtocol] = []

    static var bundleIds: Set<String> {
        if let ids { return ids }
        startObserving()
        let fresh = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        ids = fresh
        return fresh
    }

    static func isRunning(_ bundleId: String) -> Bool {
        bundleIds.contains(bundleId)
    }

    private static func startObserving() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    if let id { ids?.insert(id) } else { ids = nil }
                }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { _ in
                // Another instance of the same app may still run: rebuild on next read.
                MainActor.assumeIsolated { ids = nil }
            },
        ]
    }
}
