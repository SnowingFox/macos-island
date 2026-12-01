#!/bin/bash
# Compiles IslandTodoModel.swift with the tests in main.swift and runs them
# against the fixtures captured from lark-cli.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun swiftc -O -o "$out/lark-todo-tests" \
    "$root/boringNotch/island/todo/IslandTodoModel.swift" \
    "$here/main.swift"
"$out/lark-todo-tests" "$here/fixtures"
