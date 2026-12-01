//
//  IslandUpdater.swift
//  boringNotch
//
//  island: Island updates itself from the git clone it was built from, the
//  way Lark Mod Loader does: a cheap `git ls-remote` tells whether the
//  tracked branch moved, a fetch only happens then, and updating runs
//  `<clone>/island update` detached (fast-forward, rebuild, swap, relaunch).
//

import AppKit
import Combine
import Foundation
import LaunchAtLogin

/// Where this build came from, written into Info.plist by
/// Configuration/inject-build-info.sh.
struct IslandBuildInfo {
    let sourceRoot: String?
    let branch: String?
    let commit: String?
    let buildDate: Date?

    static let current: IslandBuildInfo = {
        let info = Bundle.main.infoDictionary ?? [:]
        func value(_ key: String) -> String? {
            let v = (info[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return v?.isEmpty == false ? v : nil
        }
        return IslandBuildInfo(
            sourceRoot: value("IslandSourceRoot"),
            branch: value("IslandBranch"),
            commit: value("IslandCommit"),
            buildDate: value("IslandBuildDate").flatMap { ISO8601DateFormatter().date(from: $0) }
        )
    }()

    var shortCommit: String { commit.map { String($0.prefix(9)) } ?? "unknown" }

    /// The `island` script in the clone, when the clone is still there.
    var cliPath: String? {
        guard let root = sourceRoot else { return nil }
        let path = (root as NSString).appendingPathComponent("island")
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }
}

struct IslandUpdateRecord: Identifiable, Decodable, Equatable {
    let at: String
    let kind: String
    let ok: Bool
    let branch: String?
    let from: String?
    let to: String?
    let commits: Int?
    let error: String?
    var id: String { at + kind + (to ?? "") }

    var date: Date? { ISO8601DateFormatter().date(from: at) }
}

@MainActor
final class IslandUpdater: ObservableObject {
    static let shared = IslandUpdater()

    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        /// Commits on the remote, or local commits this build doesn't have yet.
        case available(count: Int, subjects: [String])
        case updating
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var lastCheck: Date?
    @Published private(set) var history: [IslandUpdateRecord] = []

    /// Minutes between checks; 0 turns periodic checks off.
    @Published var intervalMinutes: Int {
        didSet { UserDefaults.standard.set(intervalMinutes, forKey: Self.intervalKey) }
    }

    static let intervalChoices = [0, 15, 30, 60, 360]
    private static let intervalKey = "IslandUpdateIntervalMinutes"
    private static let firstCheckDelay: TimeInterval = 120

    let build = IslandBuildInfo.current
    private var tick: Timer?
    private var startedAt = Date()
    private var lastTick = Date()
    private var observers: [NSObjectProtocol] = []
    /// The remote head seen by the last check, so an unchanged remote costs one ls-remote.
    private var lastRemoteHead: String?
    private var started = false

    static var stateDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["ISLAND_STATE_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Island", isDirectory: true)
    }
    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Island/update.log")
    }

    private init() {
        let stored = UserDefaults.standard.object(forKey: Self.intervalKey) as? Int
        intervalMinutes = stored ?? 15
    }

    var canUpdate: Bool { build.cliPath != nil && build.branch != nil }

    var availableCount: Int {
        if case let .available(count, _) = status { return count }
        return 0
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        startedAt = Date()
        lastTick = Date()
        applyAutostartRequest()
        reportLoginItemState()
        loadHistory()

        // One cheap tick a minute decides whether a check is due: 2 minutes
        // after launch, after a wake (a gap between ticks), and at the interval.
        tick = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.onTick() }
        }
        tick?.tolerance = 10
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                self?.check(reason: "wake")
            }
        })
        // `./island autostart on|off` asks a running Island directly.
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("island.autostart"), object: nil, queue: .main
        ) { [weak self] note in
            let value = note.object as? String
            Task { @MainActor in
                if let value { UserDefaults.standard.set(value, forKey: "IslandAutostartRequest") }
                self?.applyAutostartRequest()
                self?.reportLoginItemState()
            }
        })
    }

    private func onTick() {
        let now = Date()
        let gap = now.timeIntervalSince(lastTick)
        lastTick = now
        if gap > 180 { check(reason: "wake"); return }
        guard intervalMinutes > 0 else {
            if lastCheck == nil, now.timeIntervalSince(startedAt) >= Self.firstCheckDelay { check(reason: "launch") }
            return
        }
        if let lastCheck {
            if now.timeIntervalSince(lastCheck) >= TimeInterval(intervalMinutes * 60) { check(reason: "interval") }
        } else if now.timeIntervalSince(startedAt) >= Self.firstCheckDelay {
            check(reason: "launch")
        }
    }

    // MARK: - Login item

    /// Applies a launch-at-login request left by `./island setup|autostart`.
    private func applyAutostartRequest() {
        guard let request = UserDefaults.standard.string(forKey: "IslandAutostartRequest") else { return }
        LaunchAtLogin.isEnabled = (request == "on")
        UserDefaults.standard.removeObject(forKey: "IslandAutostartRequest")
    }

    /// For `./island doctor`.
    func reportLoginItemState() {
        UserDefaults.standard.set(LaunchAtLogin.isEnabled, forKey: "IslandLoginItemEnabled")
    }

    // MARK: - Check

    func check(reason: String = "manual") {
        guard let root = build.sourceRoot, let branch = build.branch else {
            status = .failed(build.sourceRoot == nil
                ? "This build doesn't know its git clone; build it with ./island setup."
                : "This build came from a detached HEAD; check out a branch and run ./island setup.")
            return
        }
        switch status {
        case .checking, .updating: return
        default: break
        }
        status = .checking
        let installed = build.commit
        let known = lastRemoteHead
        Task.detached(priority: .utility) {
            let result = Self.runCheck(root: root, branch: branch, installed: installed, knownRemoteHead: known)
            await MainActor.run {
                self.lastCheck = Date()
                switch result {
                case let .success((remoteHead, count, subjects)):
                    self.lastRemoteHead = remoteHead
                    self.status = count > 0 ? .available(count: count, subjects: subjects) : .upToDate
                case let .failure(error):
                    self.status = .failed(error.message)
                }
                self.loadHistory()
            }
        }
    }

    struct CheckError: Error { let message: String }

    /// ls-remote first; fetch only when the remote head isn't the one we
    /// already have. Counts commits the installed build lacks: incoming
    /// commits on origin plus local commits since this build.
    nonisolated private static func runCheck(
        root: String, branch: String, installed: String?, knownRemoteHead: String?
    ) -> Result<(String, Int, [String]), CheckError> {
        guard let line = git(root, ["ls-remote", "--quiet", "origin", "refs/heads/\(branch)"]) else {
            return .failure(CheckError(message: "Couldn't reach origin (git ls-remote failed)."))
        }
        // Empty: origin doesn't have the branch (not pushed yet). Only local
        // commits can be installed then.
        let remoteHead = line.split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "\n" })
            .first.map(String.init) ?? ""
        var revs = ["HEAD"]
        if !remoteHead.isEmpty {
            let tracking = git(root, ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/\(branch)"])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Fetch only when origin moved past what we already have locally.
            if tracking != remoteHead, git(root, ["fetch", "--quiet", "origin", branch]) == nil {
                return .failure(CheckError(message: "git fetch origin \(branch) failed."))
            }
            revs.insert("origin/\(branch)", at: 0)
        }
        // Commits this build doesn't contain: incoming on origin, plus local
        // commits made since the build (both are what `./island update` installs).
        let base = installed ?? "HEAD"
        revs.append("^\(base)")
        let countText = git(root, ["rev-list", "--count"] + revs)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = Int(countText ?? "") ?? 0
        let subjects = count == 0 ? [] : (git(root, ["log", "--format=%s", "-n", "8"] + revs) ?? "")
            .split(separator: "\n").map(String.init)
        return .success((remoteHead, count, subjects))
    }

    /// Runs git through a login shell, so the user's credential helpers,
    /// SSH agent and proxy settings apply the way they do in a terminal.
    nonisolated private static func git(_ root: String, _ args: [String], timeout: TimeInterval = 60) -> String? {
        let quoted = (["/usr/bin/git", "-C", root] + args).map(shellQuote).joined(separator: " ")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", quoted]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = env
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning { process.terminate(); return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    nonisolated static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Update

    /// Hands off to `<clone>/island update`, detached: it quits this app,
    /// swaps the bundle and opens the new one, so it must outlive us.
    func update() {
        guard let cli = build.cliPath else {
            status = .failed("The git clone this build came from is gone (\(build.sourceRoot ?? "unknown")).")
            return
        }
        let log = Self.logURL
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        let command = "nohup \(Self.shellQuote(cli)) update >> \(Self.shellQuote(log.path)) 2>&1 < /dev/null &"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            status = .updating
            // The script quits Island once the build succeeds. If it fails it
            // leaves us running: re-read the history to show why.
            Task { @MainActor in
                for _ in 0..<120 {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    self.loadHistory()
                    if let latest = self.history.first, latest.date.map({ $0 > Date().addingTimeInterval(-600) }) == true,
                       !latest.ok {
                        self.status = .failed(latest.error ?? "Update failed; see the update log.")
                        return
                    }
                }
                if self.status == .updating { self.status = .failed("Update didn't finish; see the update log.") }
            }
        } catch {
            status = .failed("Couldn't start ./island update: \(error.localizedDescription)")
        }
    }

    func revealLog() {
        let log = Self.logURL
        if FileManager.default.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            NSWorkspace.shared.open(log.deletingLastPathComponent())
        }
    }

    // MARK: - History

    private struct StateFile: Decodable {
        let history: [IslandUpdateRecord]?
        let lastCheck: String?
    }

    func loadHistory() {
        let url = Self.stateDirectory.appendingPathComponent("update.json")
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(StateFile.self, from: data) else { return }
        history = state.history ?? []
        if lastCheck == nil, let s = state.lastCheck { lastCheck = ISO8601DateFormatter().date(from: s) }
    }
}
