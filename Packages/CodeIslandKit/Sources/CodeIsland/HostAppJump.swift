import AppKit
import Darwin
import Foundation
import os
import CodeIslandCore

// island: runs the jumps HostAppJumpRouting picks — the Herdr desktop app
// and Orca (stock and forks) — and logs every route, so `log stream
// --predicate 'subsystem == "tiktok.code.island" AND category == "jump"'`
// says why a click only raised the app.

enum JumpLog {
    static let logger = Logger(subsystem: "tiktok.code.island", category: "jump")

    static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }
}

enum HostAppJump {
    typealias Runner = (
        _ path: String,
        _ args: [String],
        _ env: [String: String],
        _ timeout: TimeInterval
    ) -> Data?

    static let productionRunner: Runner = { path, args, env, timeout in
        ProcessRunner.run(path: path, args: args, env: env.isEmpty ? nil : env, timeout: timeout)
    }

    // MARK: - Targets

    /// The Herdr desktop app terminal the session runs in. Hook fields first;
    /// a session restored from disk or found by discovery has none, so the
    /// CLI process's own environment is read instead.
    static func herdrAppTarget(for session: SessionSnapshot) -> HerdrAppJumpTarget? {
        guard !session.isRemote else { return nil }
        if let target = HostAppJumpRouting.herdrApp(
            termBundleId: session.termBundleId,
            terminalId: session.herdrAppTerminalId,
            appHome: session.herdrAppHome
        ) {
            return target
        }
        // Only look at the process when nothing says it's elsewhere.
        guard session.termBundleId == nil || HostAppJumpRouting.isHerdrAppBundle(session.termBundleId),
              let env = liveEnvironment(of: session) else { return nil }
        return HostAppJumpRouting.herdrApp(environment: env)
    }

    /// The Orca build + terminal the session runs in, or nil when it isn't
    /// an Orca session. Missing hook fields are filled from the live process.
    static func orcaTarget(for session: SessionSnapshot) -> OrcaJumpTarget? {
        guard !session.isRemote,
              let fromHook = HostAppJumpRouting.orca(
                termBundleId: session.termBundleId,
                termApp: session.termApp,
                terminalHandle: session.orcaTerminalHandle,
                worktreeId: session.orcaWorktreeId,
                cliBinDir: session.orcaCliBinDir,
                userDataPath: session.orcaUserDataPath
              ) else { return nil }
        if fromHook.bundleId != nil, fromHook.terminalHandle != nil,
           fromHook.cliPath != nil, fromHook.userDataPath != nil {
            return fromHook
        }
        guard let env = liveEnvironment(of: session),
              let live = HostAppJumpRouting.orca(environment: env) else { return fromHook }
        // The hook's handle is the session's own; the live process can only
        // add what the hook (or an older bridge) didn't carry.
        return OrcaJumpTarget(
            bundleId: fromHook.bundleId ?? live.bundleId,
            terminalHandle: fromHook.terminalHandle ?? live.terminalHandle,
            cliPath: fromHook.cliPath ?? live.cliPath,
            userDataPath: fromHook.userDataPath ?? live.userDataPath
        )
    }

    // MARK: - Herdr desktop app

    /// `herdr-app` is the app's own binary; the one inside the bundle that
    /// owns the session is asked, so Herdr Dev's terminals go to Herdr Dev.
    static func herdrAppExecutable(for bundleId: String) -> String? {
        if let url = TerminalActivator.appURL(forBundleId: bundleId),
           let exec = Bundle(url: url)?.executableURL?.path,
           FileManager.default.isExecutableFile(atPath: exec) {
            return exec
        }
        if bundleId == "dev.herdr.app" {
            let fallback = NSHomeDirectory() + "/.local/bin/herdr-app"
            if FileManager.default.isExecutableFile(atPath: fallback) { return fallback }
        }
        return nil
    }

    private static func herdrAppEnv(_ target: HerdrAppJumpTarget) -> [String: String] {
        target.appHome.map { ["HERDR_APP_HOME": $0] } ?? [:]
    }

    /// Shows the terminal: switches space and tab, focuses its pane.
    /// `agent.focus` covers agents and their sub-agents; `pane.focus` covers a
    /// plain shell terminal, which `agent.focus` refuses.
    static func focusHerdrApp(_ target: HerdrAppJumpTarget, runner: Runner = productionRunner) -> Bool {
        guard let exec = herdrAppExecutable(for: target.bundleId) else {
            JumpLog.error("herdr-app: no executable for \(target.bundleId)")
            return false
        }
        let env = herdrAppEnv(target)
        for command in ["agent.focus", "pane.focus"] {
            let output = runner(exec, ["do", command, "--terminal", target.terminalId], env, 2)
            if HostAppJumpRouting.herdrAppCommandSucceeded(output) {
                JumpLog.info("herdr-app \(command) \(target.terminalId): ok")
                return true
            }
            let detail = output.flatMap { String(data: $0, encoding: .utf8) } ?? "no output / non-zero exit"
            JumpLog.error("herdr-app \(command) \(target.terminalId) failed: \(detail.prefix(200))")
        }
        return false
    }

    static func isHerdrAppFocused(_ target: HerdrAppJumpTarget, runner: Runner = productionRunner) -> Bool {
        guard let exec = herdrAppExecutable(for: target.bundleId),
              let status = runner(exec, ["status"], herdrAppEnv(target), 1) else { return false }
        let ls = runner(exec, ["ls"], herdrAppEnv(target), 1)
        return HostAppJumpRouting.herdrAppIsFocused(terminalId: target.terminalId, statusJSON: status, lsJSON: ls)
    }

    // MARK: - Orca

    /// The Orca app to raise: the session's own build, else whichever Orca
    /// build is running, else stock Orca.
    static func orcaBundleId(for target: OrcaJumpTarget) -> String {
        if let bundleId = target.bundleId { return bundleId }
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        return running.first(where: HostAppJumpRouting.isOrcaBundle) ?? HostAppJumpRouting.stockOrcaBundleId
    }

    /// The fork's own CLI: the hook's `ORCA_CLI_BIN_DIR` when it still
    /// exists, else the `orca` inside the app bundle that owns the session.
    /// Never the `orca` on PATH: on this Mac that one belongs to a different
    /// fork and reads a different runtime file.
    static func orcaCLI(for target: OrcaJumpTarget, bundleId: String) -> String? {
        if let path = target.cliPath, FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        if let url = TerminalActivator.appURL(forBundleId: bundleId) {
            let path = HostAppJumpRouting.orcaCLIPath(appBundlePath: url.path)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// The fork's data folder: the hook's, else the app's default one
    /// (`~/Library/Application Support/<app name>`), which is where every
    /// Orca build keeps `orca-runtime.json`.
    static func orcaUserDataPath(for target: OrcaJumpTarget, bundleId: String) -> String? {
        if let path = target.userDataPath { return path }
        guard let url = TerminalActivator.appURL(forBundleId: bundleId) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        let support = NSHomeDirectory() + "/Library/Application Support/"
        // Stock Orca's folder is lowercase `orca`; forks use their app name.
        for candidate in [name, name.lowercased()] {
            let dir = support + candidate
            if FileManager.default.fileExists(atPath: dir + "/orca-runtime.json") { return dir }
        }
        return nil
    }

    /// `orca terminal switch --terminal <handle>` with the fork's CLI and data.
    static func switchOrca(
        _ target: OrcaJumpTarget,
        bundleId: String,
        runner: Runner = productionRunner
    ) -> Bool {
        guard let handle = target.terminalHandle else {
            JumpLog.info("orca: no terminal handle, app-level only (\(bundleId))")
            return false
        }
        guard let cli = orcaCLI(for: target, bundleId: bundleId) else {
            JumpLog.error("orca: no CLI for \(bundleId)")
            return false
        }
        var env: [String: String] = [:]
        if let data = orcaUserDataPath(for: target, bundleId: bundleId) {
            env["ORCA_USER_DATA_PATH"] = data
        }
        let output = runner(cli, ["terminal", "switch", "--terminal", handle, "--json"], env, 3)
        if HostAppJumpRouting.orcaCommandSucceeded(output) {
            JumpLog.info("orca terminal switch \(handle): ok via \(cli)")
            return true
        }
        let code = HostAppJumpRouting.orcaErrorCode(output) ?? "no output / non-zero exit"
        JumpLog.error("orca terminal switch \(handle) failed (\(code)) via \(cli), data \(env["ORCA_USER_DATA_PATH"] ?? "default")")
        return false
    }

    // MARK: - AppleScript with a log

    /// Like `AppleScriptRunner.launch` (nobody waits), but a failing script
    /// is logged with osascript's message. `-1743` is macOS refusing Island's
    /// Apple Events: System Settings › Privacy & Security › Automation.
    static func launchLoggedAppleScript(_ source: String, label: String, runner: AppleScriptRunner) {
        guard !RuntimeEnvironment.isRunningTests else {
            runner.launch(source)
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        proc.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.terminationHandler = { finished in
            let message = String(
                data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8
            )?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if finished.terminationStatus == 0 {
                JumpLog.info("\(label): script ok")
            } else if message.contains("-1743") {
                JumpLog.error("\(label): Automation permission denied for Island (-1743); allow it in System Settings › Privacy & Security › Automation")
            } else {
                JumpLog.error("\(label): script failed (\(finished.terminationStatus)): \(message.prefix(300))")
            }
        }
        do { try proc.run() } catch {
            JumpLog.error("\(label): osascript did not start: \(error.localizedDescription)")
        }
    }

    // MARK: - Live process environment

    /// The jump variables of the CLI process, or of the nearest ancestor that
    /// has them (a wrapper may have cleared its own env). Same-user processes
    /// only: KERN_PROCARGS2 refuses others.
    static func liveEnvironment(of session: SessionSnapshot) -> [String: String]? {
        guard var pid = session.cliPid, pid > 1 else { return nil }
        for _ in 0..<4 {
            if let env = environment(of: pid),
               env["HC_TERMINAL_ID"] != nil || env["ORCA_TERMINAL_HANDLE"] != nil || env["ORCA_WORKTREE_ID"] != nil {
                return env
            }
            guard let parent = parentPID(of: pid), parent > 1 else { break }
            pid = parent
        }
        return nil
    }

    private static func environment(of pid: pid_t) -> [String: String]? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return ProcArgsParser.parse(
            Array(buffer.prefix(size)),
            environmentKeys: HostAppJumpRouting.environmentKeys
        )?.environment
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
