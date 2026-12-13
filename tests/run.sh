#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/codex-pencil-test.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
src=skills/codex-pencil/assets/Sources
sources=()
for file in "$src"/*.swift; do
  [[ "$(basename "$file")" == main.swift ]] || sources+=("$file")
done
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" "${sources[@]}" tests/main.swift -o "$tmp/tests"
"$tmp/tests" "$tmp"
