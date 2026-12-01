import Foundation

// island: click-to-jump targets for terminal hosts that put many sessions in
// one window and ship a CLI that can show one of them: the Herdr desktop app
// (herdr-app on herdr-core) and Orca with its forks. Pure: the session's
// captured fields or its live environment in, a target out, so the choice can
// be tested against real `env` / CLI output without running anything.

/// A Herdr desktop app terminal: `herdr-app do agent.focus --terminal <id>`.
public struct HerdrAppJumpTarget: Equatable, Sendable {
    /// `dev.herdr.app`, `dev.herdr.app.dev`, … the app to raise.
    public let bundleId: String
    /// herdr-core's terminal address (`HC_TERMINAL_ID`, e.g. `t2k`).
    public let terminalId: String
    /// `HERDR_APP_HOME`: which running window to ask (Herdr Dev sets one).
    public let appHome: String?

    public init(bundleId: String, terminalId: String, appHome: String?) {
        self.bundleId = bundleId
        self.terminalId = terminalId
        self.appHome = appHome
    }
}

/// An Orca (or Orca fork) terminal: `orca terminal switch --terminal <handle>`
/// run with that fork's own CLI and user-data folder.
public struct OrcaJumpTarget: Equatable, Sendable {
    /// The Orca build the session runs in; nil when only TERM_PROGRAM said Orca.
    public let bundleId: String?
    public let terminalHandle: String?
    /// The fork's own `orca` binary, from `ORCA_CLI_BIN_DIR`, when it is one.
    public let cliPath: String?
    /// `ORCA_USER_DATA_PATH`: without it a fork's CLI reads stock Orca's
    /// runtime file and answers `runtime_unavailable`.
    public let userDataPath: String?

    public init(bundleId: String?, terminalHandle: String?, cliPath: String?, userDataPath: String?) {
        self.bundleId = bundleId
        self.terminalHandle = terminalHandle
        self.cliPath = cliPath
        self.userDataPath = userDataPath
    }
}

public enum HostAppJumpRouting {
    /// Variables read from a CLI process at jump time. A subset of what the
    /// hook captures, enough to rebuild a target for a session restored from
    /// disk or found by discovery, which carries no hook fields.
    public static let environmentKeys: Set<String> = [
        "__CFBundleIdentifier", "TERM_PROGRAM",
        "HC_TERMINAL_ID", "HERDR_APP_HOME",
        "ORCA_TERMINAL_HANDLE", "ORCA_WORKTREE_ID", "ORCA_CLI_BIN_DIR", "ORCA_USER_DATA_PATH",
    ]

    /// The stock Orca build; forks keep the `.orca` suffix
    /// (`com.bytedance.ttadk.orca`, `com.bytedance.tmates.orca`).
    public static let stockOrcaBundleId = "com.stablyai.orca"

    public static func isHerdrAppBundle(_ bundleId: String?) -> Bool {
        guard let id = bundleId?.lowercased() else { return false }
        return id == "dev.herdr.app" || id.hasPrefix("dev.herdr.app.")
    }

    public static func isOrcaBundle(_ bundleId: String?) -> Bool {
        guard let id = bundleId?.lowercased(), !id.isEmpty else { return false }
        return id == stockOrcaBundleId || id.hasSuffix(".orca")
    }

    /// herdr-core addresses are short tokens (`t2k`, `t1d`). Anything else is
    /// refused: it becomes a CLI argument, and one starting like an option
    /// would be read as one.
    public static func isValidHerdrTerminalId(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64, !id.hasPrefix("-") else { return false }
        return id.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || "_.:-".unicodeScalars.contains($0)
        }
    }

    public static func herdrApp(
        termBundleId: String?,
        terminalId: String?,
        appHome: String?
    ) -> HerdrAppJumpTarget? {
        guard let bundleId = termBundleId, isHerdrAppBundle(bundleId),
              let id = terminalId?.trimmingCharacters(in: .whitespacesAndNewlines),
              isValidHerdrTerminalId(id) else { return nil }
        let home = appHome?.trimmingCharacters(in: .whitespacesAndNewlines)
        return HerdrAppJumpTarget(
            bundleId: bundleId,
            terminalId: id,
            appHome: (home?.hasPrefix("/") == true) ? home : nil
        )
    }

    public static func herdrApp(environment env: [String: String]) -> HerdrAppJumpTarget? {
        herdrApp(
            termBundleId: env["__CFBundleIdentifier"],
            terminalId: env["HC_TERMINAL_ID"],
            appHome: env["HERDR_APP_HOME"]
        )
    }

    /// Whether anything says the session runs in Orca.
    public static func isOrcaSession(
        termBundleId: String?, termApp: String?, terminalHandle: String?, worktreeId: String?
    ) -> Bool {
        terminalHandle?.isEmpty == false
            || worktreeId?.isEmpty == false
            || isOrcaBundle(termBundleId)
            || termApp?.lowercased() == "orca"
    }

    public static func orca(
        termBundleId: String?,
        termApp: String?,
        terminalHandle: String?,
        worktreeId: String?,
        cliBinDir: String?,
        userDataPath: String?
    ) -> OrcaJumpTarget? {
        guard isOrcaSession(
            termBundleId: termBundleId, termApp: termApp,
            terminalHandle: terminalHandle, worktreeId: worktreeId
        ) else { return nil }
        let handle = terminalHandle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = userDataPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        return OrcaJumpTarget(
            bundleId: isOrcaBundle(termBundleId) ? termBundleId : nil,
            terminalHandle: (handle?.isEmpty == false && handle?.hasPrefix("-") == false) ? handle : nil,
            cliPath: orcaCLIPath(binDir: cliBinDir),
            userDataPath: (data?.hasPrefix("/") == true) ? data : nil
        )
    }

    public static func orca(environment env: [String: String]) -> OrcaJumpTarget? {
        orca(
            termBundleId: env["__CFBundleIdentifier"],
            termApp: env["TERM_PROGRAM"],
            terminalHandle: env["ORCA_TERMINAL_HANDLE"],
            worktreeId: env["ORCA_WORKTREE_ID"],
            cliBinDir: env["ORCA_CLI_BIN_DIR"],
            userDataPath: env["ORCA_USER_DATA_PATH"]
        )
    }

    /// `ORCA_CLI_BIN_DIR` arrives in a hook payload and the binary under it is
    /// run on a click, so it is trusted for where an Orca app is installed,
    /// never for what runs: only `<something>.app/Contents/Resources/bin` is
    /// accepted, and the binary run is always the `orca` inside it.
    public static func orcaCLIPath(binDir: String?) -> String? {
        guard var dir = binDir?.trimmingCharacters(in: .whitespacesAndNewlines),
              dir.hasPrefix("/") else { return nil }
        while dir.count > 1, dir.hasSuffix("/") { dir.removeLast() }
        let components = (dir as NSString).pathComponents
        guard components.count >= 5,
              !components.contains(".."),
              components.suffix(3) == ["Contents", "Resources", "bin"],
              components[components.count - 4].lowercased().hasSuffix(".app") else { return nil }
        return dir + "/orca"
    }

    /// The `orca` binary inside an app bundle.
    public static func orcaCLIPath(appBundlePath: String) -> String {
        var path = appBundlePath
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path + "/Contents/Resources/bin/orca"
    }

    // MARK: - CLI output

    /// `herdr-app status`: is `terminalId` the one on screen? Its `agent` is
    /// the terminal `agent.focus`/`pane.focus` last chose. When it names
    /// another (a non-agent pane was clicked since), the focused pane decides,
    /// looked up in `herdr-app ls`.
    public static func herdrAppIsFocused(terminalId: String, statusJSON: Data, lsJSON: Data?) -> Bool {
        guard let status = try? JSONSerialization.jsonObject(with: statusJSON) as? [String: Any] else {
            return false
        }
        let focusedPane = status["focused_pane"] as? String
        if let lsJSON, let focusedPane,
           let pane = herdrAppPane(ofTerminal: terminalId, lsJSON: lsJSON) {
            return pane == focusedPane
        }
        return (status["agent"] as? String) == terminalId
    }

    /// The pane showing `terminalId` in `herdr-app ls` output.
    public static func herdrAppPane(ofTerminal terminalId: String, lsJSON: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: lsJSON) as? [String: Any],
              let spaces = root["spaces"] as? [[String: Any]] else { return nil }
        func search(_ terminals: [[String: Any]]) -> String? {
            for terminal in terminals {
                if terminal["terminal"] as? String == terminalId {
                    return terminal["pane"] as? String
                }
                if let subs = terminal["sub_agents"] as? [[String: Any]], let found = search(subs) {
                    return found
                }
            }
            return nil
        }
        for space in spaces {
            for tab in space["tabs"] as? [[String: Any]] ?? [] {
                if let found = search(tab["terminals"] as? [[String: Any]] ?? []) { return found }
            }
        }
        return nil
    }

    /// `herdr-app do` prints `{ "error": … }` and exits 1 on failure; anything
    /// else it printed is what the command did.
    public static func herdrAppCommandSucceeded(_ output: Data?) -> Bool {
        guard let output else { return false }
        if let json = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
           json["error"] != nil {
            return false
        }
        return true
    }

    /// `orca … --json` exits 0 even when it failed; `ok` says which.
    public static func orcaCommandSucceeded(_ output: Data?) -> Bool {
        guard let output,
              let json = try? JSONSerialization.jsonObject(with: output) as? [String: Any] else {
            return false
        }
        return json["ok"] as? Bool == true
    }

    /// The error code of a failed `orca … --json` run, for the log.
    public static func orcaErrorCode(_ output: Data?) -> String? {
        guard let output,
              let json = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let error = json["error"] as? [String: Any] else { return nil }
        return error["code"] as? String
    }
}
