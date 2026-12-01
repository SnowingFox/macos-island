//
//  IslandLarkTodo.swift
//  Island
//
//  Lark tasks for the Todo tab, through the user's own lark-cli. Nothing is
//  sent anywhere except by running lark-cli; task titles are never logged.
//

import AppKit
import Defaults
import Foundation
import os

extension Defaults.Keys {
    /// Which todos the tab lists: IslandTodoSourceSetting raw value.
    static let islandTodoSource = Key<String>("islandTodoSource", default: IslandTodoSourceSetting.auto.rawValue)
    /// Where a new todo goes when Lark is connected: IslandTodoSource raw value.
    static let islandTodoNewTarget = Key<String>("islandTodoNewTarget", default: IslandTodoSource.lark.rawValue)
    /// lark-cli path; empty means find it through the login shell.
    static let islandLarkCLIPath = Key<String>("islandLarkCLIPath", default: "")
}

private let larkLog = Logger(subsystem: "tiktok.code.island", category: "lark-todo")

// MARK: - lark-cli

/// Finds and runs lark-cli. It is a node script (`#!/usr/bin/env node`), and
/// apps started from Finder get a minimal PATH, so both lark-cli and the PATH
/// that finds node come from the user's login shell, once.
enum IslandLarkCLI {
    struct Resolved: Equatable {
        let path: String
        let environment: [String: String]
    }

    private static let cache = ResolvedCache()

    /// Clears the cached location (after the path override changes).
    static func invalidate() { cache.clear() }

    static func resolve() async -> Resolved? {
        if let hit = cache.get() { return hit }
        let override = Defaults[.islandLarkCLIPath].trimmingCharacters(in: .whitespacesAndNewlines)
        let found = await Task.detached(priority: .utility) { () -> Resolved? in
            let shell = loginShellLookup()
            var env = ProcessInfo.processInfo.environment
            if let path = shell.path { env["PATH"] = path }
            let candidates: [String] = [
                override.isEmpty ? nil : (override as NSString).expandingTildeInPath,
                shell.larkCLI,
                NSHomeDirectory() + "/n/bin/lark-cli",
                "/opt/homebrew/bin/lark-cli",
                "/usr/local/bin/lark-cli",
                NSHomeDirectory() + "/.npm-global/bin/lark-cli",
                NSHomeDirectory() + "/.local/bin/lark-cli",
                NSHomeDirectory() + "/.bun/bin/lark-cli",
            ].compactMap { $0 }
            guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                return nil
            }
            let dir = (path as NSString).deletingLastPathComponent
            let current = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            if !current.split(separator: ":").contains(Substring(dir)) {
                env["PATH"] = dir + ":" + current
            }
            return Resolved(path: path, environment: env)
        }.value
        cache.set(found)
        return found
    }

    /// The login shell's `command -v lark-cli` and PATH. Interactive (`-i`)
    /// because version managers (n, nvm, bun) are often set up in .zshrc.
    private static func loginShellLookup() -> (larkCLI: String?, path: String?) {
        let script = #"printf '__ISLAND_LARK__%s\n__ISLAND_PATH__%s\n' "$(command -v lark-cli)" "$PATH""#
        let result = IslandProcess.run(
            executable: "/bin/zsh", arguments: ["-lic", script],
            environment: ProcessInfo.processInfo.environment, timeout: 8
        )
        let text = String(decoding: result.stdout, as: UTF8.self)
        var larkCLI: String?
        var path: String?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("__ISLAND_LARK__") {
                let v = line.dropFirst("__ISLAND_LARK__".count)
                if v.hasPrefix("/") { larkCLI = String(v) }
            } else if line.hasPrefix("__ISLAND_PATH__") {
                let v = line.dropFirst("__ISLAND_PATH__".count)
                if !v.isEmpty { path = String(v) }
            }
        }
        return (larkCLI, path)
    }

    /// Runs `lark-cli <arguments>` and returns stdout. lark-cli prints its
    /// error envelope to stderr and exits non-zero.
    static func run(_ arguments: [String], timeout: TimeInterval = 10) async throws -> Data {
        guard let cli = await resolve() else { throw IslandLarkFailure.notInstalled }
        let result = await Task.detached(priority: .userInitiated) {
            IslandProcess.run(executable: cli.path, arguments: arguments,
                              environment: cli.environment, timeout: timeout)
        }.value
        if result.timedOut { throw IslandLarkFailure.timedOut }
        if result.status == 0 { return result.stdout }
        if let failure = IslandLarkParse.failure(fromStderr: result.stderr) { throw failure }
        if let failure = IslandLarkParse.failure(fromStderr: result.stdout) { throw failure }
        larkLog.error("lark-cli \(arguments.first ?? "", privacy: .public) exited \(result.status)")
        throw IslandLarkFailure.failed("lark-cli exited with status \(result.status).")
    }

    private final class ResolvedCache: @unchecked Sendable {
        private let lock = NSLock()
        /// nil: not looked up yet; .some(nil): looked up, not found.
        private var value: Resolved??
        func get() -> Resolved?? { lock.lock(); defer { lock.unlock() }; return value }
        func set(_ v: Resolved?) { lock.lock(); value = .some(v); lock.unlock() }
        func clear() { lock.lock(); value = nil; lock.unlock() }
    }
}

/// A child process with a timeout; stdout and stderr are drained while it runs.
enum IslandProcess {
    struct Result {
        var status: Int32
        var stdout: Data
        var stderr: Data
        var timedOut: Bool
    }

    static func run(executable: String, arguments: [String], environment: [String: String],
                    timeout: TimeInterval) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err

        let group = DispatchGroup()
        var stdout = Data(), stderr = Data()
        do {
            try process.run()
        } catch {
            return Result(status: -1, stdout: Data(), stderr: Data(error.localizedDescription.utf8), timedOut: false)
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            stdout = out.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            stderr = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        var timedOut = false
        if group.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            _ = group.wait(timeout: .now() + 2)
        }
        process.waitUntilExit()
        return Result(status: process.terminationStatus, stdout: stdout, stderr: stderr, timedOut: timedOut)
    }
}

// MARK: - Store

@MainActor
final class IslandTodoStore: ObservableObject {
    static let shared = IslandTodoStore()

    enum LarkState: Equatable {
        /// Settings say Local: lark-cli is never run.
        case off
        /// Not checked yet.
        case unknown
        case connected(openId: String)
        case unavailable(IslandLarkFailure)
    }

    @Published private(set) var larkState: LarkState = .unknown
    @Published private(set) var larkTasks: [IslandLarkTask] = []
    /// The last failed call while connected (list, create, complete).
    @Published private(set) var callError: IslandLarkFailure?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isCreating = false
    /// Tasks with a complete / reopen in flight.
    @Published private(set) var busy: Set<String> = []

    private var lastRefresh: Date?
    /// Offscreen renders: show the sample state, never run lark-cli.
    private var renderMode = false
    /// Offscreen renders: local todos to show instead of TodoListManager's.
    @Published var renderLocalItems: [TodoItem]?
    private var visibleLoop: Task<Void, Never>?
    private static let refreshInterval: TimeInterval = 60
    /// Recheck sign-in at most this often while it works.
    private static let authRecheck: TimeInterval = 600
    private var lastAuthCheck: Date?

    private init() {
        larkTasks = Self.loadCache()
    }

    var setting: IslandTodoSourceSetting {
        IslandTodoSourceSetting(rawValue: Defaults[.islandTodoSource]) ?? .auto
    }

    var isConnected: Bool {
        if case .connected = larkState { return true }
        return false
    }

    /// Whether the tab lists Lark tasks / local todos.
    var showsLark: Bool { setting != .local && isConnected }
    var showsLocal: Bool { setting != .lark || !isConnected }

    /// Where a new todo goes.
    var newTarget: IslandTodoSource {
        guard showsLark else { return .local }
        if setting == .lark { return .lark }
        return IslandTodoSource(rawValue: Defaults[.islandTodoNewTarget]) ?? .lark
    }

    func setNewTarget(_ target: IslandTodoSource) {
        Defaults[.islandTodoNewTarget] = target.rawValue
        objectWillChange.send()
    }

    // MARK: Visibility

    /// The tab appeared: refresh if stale, then every minute while visible.
    func tabAppeared() {
        guard !renderMode else { return }
        visibleLoop?.cancel()
        visibleLoop = Task { [weak self] in
            await self?.refresh(force: false)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.refreshInterval * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.refresh(force: false)
            }
        }
    }

    func tabDisappeared() {
        visibleLoop?.cancel()
        visibleLoop = nil
    }

    /// Settings changed (source or lark-cli path).
    func settingsChanged() {
        IslandLarkCLI.invalidate()
        lastAuthCheck = nil
        lastRefresh = nil
        callError = nil
        if setting == .local { larkState = .off } else if larkState == .off { larkState = .unknown }
        Task { await refresh(force: true) }
    }

    // MARK: Calls

    func refresh(force: Bool) async {
        guard !renderMode else { return }
        guard setting != .local else { larkState = .off; return }
        if !force, let last = lastRefresh, Date().timeIntervalSince(last) < Self.refreshInterval - 1 { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        guard await ensureSignedIn(force: force) else { return }
        do {
            let data = try await IslandLarkCLI.run(
                ["task", "+get-my-tasks", "--complete=false", "--page-all", "--as", "user", "--format", "json"],
                timeout: 15
            )
            let tasks = try IslandLarkParse.taskList(data)
            larkTasks = tasks
            callError = nil
            lastRefresh = Date()
            Self.saveCache(tasks)
            larkLog.info("listed \(tasks.count) Lark tasks")
        } catch let failure as IslandLarkFailure {
            handle(failure, during: "list")
        } catch {
            handle(.failed(error.localizedDescription), during: "list")
        }
    }

    /// Checks `lark-cli auth status`; true when a user identity can be used.
    @discardableResult
    func ensureSignedIn(force: Bool) async -> Bool {
        if !force, case .connected = larkState, let last = lastAuthCheck,
           Date().timeIntervalSince(last) < Self.authRecheck {
            return true
        }
        do {
            let data = try await IslandLarkCLI.run(["auth", "status"], timeout: 8)
            lastAuthCheck = Date()
            if let openId = IslandLarkParse.signedInOpenId(data) {
                larkState = .connected(openId: openId)
                return true
            }
            larkState = .unavailable(.notSignedIn)
        } catch let failure as IslandLarkFailure {
            larkState = .unavailable(failure == .timedOut ? .timedOut : failure)
        } catch {
            larkState = .unavailable(.failed(error.localizedDescription))
        }
        return false
    }

    /// Creates a Lark task assigned to me, due on `due`'s day.
    func create(title: String, due: Date?) async -> Bool {
        guard case .connected(let openId) = larkState else { return false }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        isCreating = true
        defer { isCreating = false }
        var args = ["task", "+create", "--summary", trimmed, "--assignee", openId,
                    "--idempotency-key", UUID().uuidString, "--as", "user", "--format", "json"]
        if let due {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            args += ["--due", f.string(from: due)]
        }
        do {
            let data = try await IslandLarkCLI.run(args, timeout: 15)
            if let task = try IslandLarkParse.singleTask(data) {
                larkTasks.insert(task, at: 0)
                Self.saveCache(larkTasks)
            }
            callError = nil
            return true
        } catch let failure as IslandLarkFailure {
            handle(failure, during: "create")
        } catch {
            handle(.failed(error.localizedDescription), during: "create")
        }
        return false
    }

    func setCompleted(_ task: IslandLarkTask, _ done: Bool) async {
        guard !busy.contains(task.guid) else { return }
        busy.insert(task.guid)
        defer { busy.remove(task.guid) }
        update(task.guid) { $0.completed = done }
        do {
            _ = try await IslandLarkCLI.run(
                ["task", done ? "+complete" : "+reopen", "--task-id", task.guid, "--as", "user", "--format", "json"],
                timeout: 15
            )
            callError = nil
            Self.saveCache(larkTasks)
        } catch let failure as IslandLarkFailure {
            update(task.guid) { $0.completed = !done }
            handle(failure, during: done ? "complete" : "reopen")
        } catch {
            update(task.guid) { $0.completed = !done }
            handle(.failed(error.localizedDescription), during: done ? "complete" : "reopen")
        }
    }

    func open(_ task: IslandLarkTask) {
        guard let url = task.url else { return }
        NSWorkspace.shared.open(url)
    }

    func dismissError() { callError = nil }

    private func update(_ guid: String, _ change: (inout IslandLarkTask) -> Void) {
        guard let i = larkTasks.firstIndex(where: { $0.guid == guid }) else { return }
        change(&larkTasks[i])
    }

    private func handle(_ failure: IslandLarkFailure, during action: String) {
        larkLog.error("lark \(action, privacy: .public) failed: \(String(describing: failure), privacy: .public)")
        switch failure {
        case .notInstalled, .notSignedIn:
            larkState = .unavailable(failure)
        default:
            callError = failure
        }
    }

    // MARK: Cache

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Island", isDirectory: true)
        return dir.appendingPathComponent("lark-tasks.json")
    }

    private static func loadCache() -> [IslandLarkTask] {
        guard let data = try? Data(contentsOf: cacheURL) else { return [] }
        return (try? JSONDecoder().decode([IslandLarkTask].self, from: data)) ?? []
    }

    private static func saveCache(_ tasks: [IslandLarkTask]) {
        let url = cacheURL
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(tasks) else { return }
        try? data.write(to: url, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: Render samples (`--render-host-tabs`)

    func applyRenderSample(_ name: String, tasks: [IslandLarkTask] = []) {
        renderMode = true
        tabDisappeared()
        switch name {
        case "connected":
            larkState = .connected(openId: "ou_sample")
            larkTasks = tasks
            callError = nil
        case "disconnected":
            larkState = .unavailable(.notSignedIn)
            larkTasks = []
            callError = nil
        case "error":
            larkState = .connected(openId: "ou_sample")
            larkTasks = tasks
            callError = .failed("The task with guid '…' cannot be found or has been deleted.")
        default:
            larkState = .unknown
            larkTasks = []
            callError = nil
        }
    }
}
