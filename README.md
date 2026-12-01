<p align="center">
  <img src="boringNotch/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" alt="Island" width="128" />
</p>

<h1 align="center">Island</h1>

<p align="center">
  <strong>Your coding agents, music, todos and translation in the MacBook notch</strong>
</p>

<p align="center">
  <a href="https://github.com/SnowingFox/macos-island/actions/workflows/ci.yml"><img src="https://github.com/SnowingFox/macos-island/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="https://github.com/SnowingFox/macos-island/releases/latest"><img src="https://img.shields.io/github/v/release/SnowingFox/macos-island" alt="Latest release" /></a>
</p>

---

## What is Island?

Island is macos-island with [CodeIsland](https://github.com/wxtsky/CodeIsland)'s agent panel
built in. Hover over the notch to see what your Claude Code, Codex, Cursor and Gemini CLI
sessions are doing, answer them without switching windows, and use the other tabs for music,
todos, your day and translation. The UI is drawn in a pixel style throughout.

## Features

### 🤖 Agents
- Live status of Claude Code, Codex, Cursor and Gemini CLI sessions
- Approve or deny tool calls and answer agent questions from the notch
- Click a session card to jump to its own terminal: the Herdr pane, the Orca tab or the Ghostty window it runs in

### 🎵 Music
- Now Playing for Apple Music, Spotify and any app that reports to Now Playing, with playback controls

### ✅ Todo
- Quick task list with due dates, grouped by day

### 📅 Today
- Calendar events and weather for the day

### 🌐 Translate
- Select text anywhere and press **⌘T** (change it in **Settings → Translate**)
- Google, Microsoft, or a local [magpie](https://usemagpie.ai) gateway (any OpenAI-compatible endpoint); its API key is kept in the Keychain
- Dictionary and explain cards for single words

## Install

Requires macOS 26. Builds are universal (Apple Silicon and Intel).

### From a release

Download `Island-<version>.dmg` from [Releases](https://github.com/SnowingFox/macos-island/releases/latest),
drag Island to Applications and open it.

The app is ad-hoc signed and not notarized, so macOS blocks the first launch. Right-click
Island → Open, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Island.app
```

A release copy doesn't update itself; download the next release to update.

### From source, with updates from git

You need Xcode 26.

```sh
git clone https://github.com/SnowingFox/macos-island.git ~/dev/macos-island
cd ~/dev/macos-island
./island setup
```

`setup` builds a Release Island, installs it to `~/Applications/Island.app`, turns on
launch at login and opens it. Clone outside `~/Desktop`, `~/Documents` and
`~/Downloads` (macOS privacy protection covers them).

Island installs from its git clone and updates itself from it: the app is built from your
checkout and updated by fast-forwarding the tracked branch. It checks the remote 2 minutes
after it starts, after your Mac wakes and every 15 minutes (change this in
**Settings → Updates**). A check is one `git ls-remote`, and it fetches only when the branch
moved. When new commits are there, the menu bar item shows **Update Island**, and
Settings → Updates lists them. Updating fast-forwards the branch, rebuilds, swaps the app
and relaunches; a failed build moves the branch back and leaves the installed app alone.
Updates refuse while tracked files have local changes.

| | |
| --- | --- |
| `./island update` | Fast-forward, rebuild, swap the app, relaunch (`--force` rebuilds even when up to date) |
| `./island check` | Show the commits waiting on the remote, grouped by scope |
| `./island doctor` | Check the clone, Xcode, the installed app, login item and hook socket, with a fix for each failure |
| `./island autostart on\|off` | Launch at login |
| `./island uninstall` | Remove the app and its login item |

The previous build is kept as `~/Applications/.Island.prev.app`. Logs are in
`~/Library/Logs/Island/`, update state in `~/Library/Application Support/Island/update.json`.

## Agent hooks

On first launch Island copies its hook bridge to `~/.codeisland/` and adds hook entries to
`~/.claude/settings.json`, `~/.codex/hooks.json`, `~/.cursor/hooks.json` and
`~/.gemini/settings.json`. The agents report to Island over a local socket
(`/tmp/codeisland-<uid>.sock`); nothing leaves your Mac.

To remove the hooks, use **Settings → Hooks → Uninstall** before deleting the app, or
delete the entries that run `~/.codeisland/codeisland-bridge` (or `codeisland-hook.sh`)
from those files and then remove `~/.codeisland`.

## Permissions

Island asks for these when a feature first needs them:

| Permission | Used for |
| --- | --- |
| Accessibility | Reading the selected text for Translate |
| Automation | Jumping to a Ghostty window |
| Calendar | The Today tab |
| Location | Weather in the Today tab |
| Bluetooth | Mirroring agent status to a Buddy desk device, if you turn that on |
| Local Network | Mirroring agent status to the iPhone companion, if you turn that on |

## Releases

Every merge to `master` is built and published by GitHub Actions
([`release.yml`](.github/workflows/release.yml)). The version comes from the commits since
the last `v*` tag: a `feat` commit bumps the minor version, anything else the patch. The
release gets the DMG, the zip and `SHA256SUMS.txt`. Docs-only merges and merges whose head
commit says `[skip release]` are not released. Pull requests are built by
[`ci.yml`](.github/workflows/ci.yml). See [BUILD.md](BUILD.md) for building by hand.

## Development

Open `boringNotch.xcodeproj` in Xcode 26, select the **boringNotch** scheme and **My Mac**,
and run. The project, target and module keep boring.notch's `boringNotch` names; the app is
`Island.app` with bundle id `tiktok.code.island`.

- `boringNotch/island/`: Island's tabs (Music, Todo, Today, Translate) and the git updater
- `Packages/CodeIslandKit/`: CodeIsland's agent panel, hook bridge and session model, vendored as a local Swift package; local changes are marked `// island:`

[ARCHITECTURE.md](ARCHITECTURE.md) describes the boring.notch side of the app (in Chinese).
See [CONTRIBUTING.md](CONTRIBUTING.md) for pull requests.

## Credits and licenses

- [boring.notch](https://github.com/TheBoredTeam/boring.notch), the base app (GPL-3.0, see [LICENSE](LICENSE))
- [CodeIsland](https://github.com/wxtsky/CodeIsland) by wxtsky, the agent panel (MIT, see [Packages/CodeIslandKit/LICENSE](Packages/CodeIslandKit/LICENSE))
- [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter), Now Playing on macOS 15.4 and later

Other third-party licenses are in [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES).
