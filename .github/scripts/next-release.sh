#!/bin/bash
# Works out the next release from the commits since the last v* tag and
# writes the release notes.
#
#   .github/scripts/next-release.sh <notes-file>
#
# Prints `version=<x.y.z>`, `previous=<tag or empty>` and `build=<n>` lines
# (for $GITHUB_OUTPUT), or `version=` when there is nothing new to release.
#
# Bump: a breaking change (`type!:` or a BREAKING CHANGE footer) is major from
# 1.0 on and minor before it; any `feat` is minor; everything else is patch.
set -euo pipefail

NOTES=${1:?notes file required}
REPO=${GITHUB_REPOSITORY:-SnowingFox/macos-island}

previous=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)
build=$(git rev-list --count HEAD)

if [ -z "$previous" ]; then
  version=$(sed -n 's/.*MARKETING_VERSION = \([0-9.]*\);/\1/p' boringNotch.xcodeproj/project.pbxproj | head -1)
  range=HEAD
else
  range="$previous..HEAD"
  if [ -z "$(git rev-list --no-merges "$range")" ]; then
    printf 'version=\nprevious=%s\nbuild=%s\n' "$previous" "$build"
    exit 0
  fi
  IFS=. read -r major minor patch <<<"${previous#v}"
  subjects=$(git log --no-merges --format=%s "$range")
  bodies=$(git log --no-merges --format=%b "$range")
  if grep -qE '^[a-z]+(\([^)]*\))?!:' <<<"$subjects" || grep -q '^BREAKING[ -]CHANGE' <<<"$bodies"; then
    if [ "$major" -ge 1 ]; then major=$((major + 1)); minor=0; else minor=$((minor + 1)); fi
    patch=0
  elif grep -qE '^feat(\([^)]*\))?:' <<<"$subjects"; then
    minor=$((minor + 1)); patch=0
  else
    patch=$((patch + 1))
  fi
  version="$major.$minor.$patch"
fi

# Notes: commit subjects grouped by type, then the install section.
section() { # <title> <subject regex>
  local lines
  lines=$(git log --no-merges --format='%s (%h)' "$range" | grep -E "$2" || true)
  [ -n "$lines" ] || return 0
  printf '### %s\n\n' "$1"
  sed -E 's/^[a-z]+(\([^)]*\))?!?: ?//; s/^/- /' <<<"$lines"
  printf '\n'
}
{
  printf '## Changes\n\n'
  section 'Features' '^feat(\([^)]*\))?!?:'
  section 'Fixes' '^fix(\([^)]*\))?!?:'
  section 'Performance' '^perf(\([^)]*\))?!?:'
  section 'Other' '^(chore|docs|refactor|build|ci|style|test|revert)(\([^)]*\))?!?:'
  lines=$(git log --no-merges --format='%s (%h)' "$range" \
    | grep -vE '^(feat|fix|perf|chore|docs|refactor|build|ci|style|test|revert)(\([^)]*\))?!?:' || true)
  if [ -n "$lines" ]; then printf '### Misc\n\n'; sed 's/^/- /' <<<"$lines"; printf '\n'; fi
  if [ -n "$previous" ]; then
    printf 'Full diff: https://github.com/%s/compare/%s...v%s\n\n' "$REPO" "$previous" "$version"
  fi
  cat <<EOF
## Install

Download \`Island-$version.dmg\` (or the zip), drag Island to Applications, and open it.

The app is ad-hoc signed and not notarized, so macOS blocks the first launch. Either right-click Island → Open, or run:

\`\`\`sh
xattr -dr com.apple.quarantine /Applications/Island.app
\`\`\`

Universal build (Apple Silicon and Intel). Requires macOS 26.

On first launch Island installs hooks into \`~/.claude\`, \`~/.codex\`, \`~/.cursor\` and \`~/.gemini\`, and asks for Accessibility (Translate) and Automation (jumping to Ghostty) when first needed.

To build from source and get updates from git instead:

\`\`\`sh
git clone https://github.com/$REPO.git
cd macos-island && ./island setup
\`\`\`
EOF
} >"$NOTES"

printf 'version=%s\nprevious=%s\nbuild=%s\n' "$version" "$previous" "$build"
