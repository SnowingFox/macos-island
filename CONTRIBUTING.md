# Contributing

Thanks for helping with Island.

## Before you start

- Search the existing issues first.
- For a large change, open an issue to discuss it before you write the code.

## Making changes

1. Fork the repository and clone your fork:
   ```bash
   git clone https://github.com/{your-username}/macos-island.git
   cd macos-island
   ```
2. Branch from `master`:
   ```bash
   git checkout -b feat/{your-feature-name}
   ```
3. Build and run it (see [BUILD.md](BUILD.md)) and check your change in the app.
4. Write commit messages as [Conventional Commits](https://www.conventionalcommits.org)
   (`feat: …`, `fix: …`, `perf: …`, `docs: …`). The release version is worked out from
   them: `feat` bumps the minor version, the rest the patch version.
5. Changes to the vendored CodeIsland code in `Packages/CodeIslandKit` get an
   `// island:` comment, so they stay easy to find against upstream.

## Pull requests

Open the pull request against `master`. Describe what changed and why, link the issues it
fixes, and add a screenshot or recording for UI changes. CI builds every pull request.

Merging into `master` publishes a release (see BUILD.md → CI and releases). Put
`[skip release]` in the merge commit message to merge without one.

## Reporting bugs

Include the steps to reproduce, what you expected and what happened, screenshots or error
messages, and your macOS and Island versions.

## Feature requests

Check whether it was already requested, then describe the feature and what you would use it
for.
