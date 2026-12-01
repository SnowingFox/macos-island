# Building Island

## Prerequisites

| Requirement | Version |
|-------------|---------|
| macOS | 26 |
| Xcode | 26 (CI uses 26.6) |

No Apple Developer account is needed: Island is ad-hoc signed and not notarized.

## Install from your clone

`./island setup` builds a Release Island, installs it to `~/Applications/Island.app` and
keeps it updated from the clone (`./island update`). See README → Install.

## Build in Xcode

1. Open `boringNotch.xcodeproj`
2. Select the **boringNotch** scheme and **My Mac**
3. Press **⌘R**

Xcode resolves the Swift packages (Defaults, KeyboardShortcuts, Lottie and others, plus the
local `Packages/CodeIslandKit`). If resolution fails, use **File → Packages → Resolve Package
Versions**.

## Build from the terminal

```bash
xcodebuild build \
  -project boringNotch.xcodeproj -scheme boringNotch \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ENABLE_HARDENED_RUNTIME=NO
open build/DerivedData/Build/Products/Release/Island.app
```

Keep `ENABLE_HARDENED_RUNTIME=NO` with ad-hoc signing. Under the hardened runtime, library
validation refuses `MediaRemoteAdapter.framework` (it has no matching Team ID) and the app
exits at launch.

Two build phases matter outside Xcode:

- **Embed CodeIsland Bridge** (`Configuration/embed-codeisland-bridge.sh`) builds the
  `codeisland-bridge` hook helper with SwiftPM and puts it in `Contents/Helpers/`.
- **Inject Island Build Info** (`Configuration/inject-build-info.sh`) writes `IslandSourceRoot`,
  `IslandBranch`, `IslandCommit` and `IslandBuildDate` into the built `Info.plist`. The
  in-app updater uses them to find the clone.

## Release packages

```bash
.github/scripts/build-release.sh <version> <build-number> <out-dir>
```

builds a universal (arm64 and x86_64) Release, removes `IslandSourceRoot` from the app
(it is the build machine's path, so a downloaded copy doesn't look for a clone), re-signs
it ad-hoc and writes `Island-<version>.dmg`, `Island-<version>.zip` and `SHA256SUMS.txt`.

## CI and releases

| Workflow | Runs on | Does |
|----------|---------|------|
| [`ci.yml`](.github/workflows/ci.yml) | Pull requests, pushes to branches other than `master`, manual | Lints the scripts and plists, builds the release packages, uploads the zip as an artifact for 7 days |
| [`release.yml`](.github/workflows/release.yml) | Pushes to `master` (every merged PR), manual | Picks the next version, builds the release packages, tags `v<version>` and publishes a GitHub release with them |

`release.yml` gets the version from `.github/scripts/next-release.sh`, which reads the
commits since the last `v*` tag:

- a breaking change (`type!:` or a `BREAKING CHANGE` footer) bumps the major version from
  1.0 on, and the minor version before 1.0
- any `feat` commit bumps the minor version
- everything else bumps the patch version

The build number is the commit count. The version is passed to `xcodebuild` and isn't
committed back, so `MARKETING_VERSION` in the project stays at the last version set by hand.
The release notes list the commit subjects grouped by type, then the install steps and the
checksums.

A push is not released when it only touches docs (`*.md`, `LICENSE`, issue templates and
similar) or when its head commit message contains `[skip release]`. Releases run one at a
time, in push order.

Both workflows run on GitHub's `macos-26` runner with Xcode 26.6 and use only the default
`GITHUB_TOKEN`; no secrets are needed.

## Naming

The display and product name is **Island** (`Island.app`, bundle id `tiktok.code.island`, XPC
helper `tiktok.code.island.XPCHelper`). The Xcode project, target, scheme, source folder and
Swift module keep boring.notch's `boringNotch` names, as do type prefixes such as
`BoringViewModel`.
