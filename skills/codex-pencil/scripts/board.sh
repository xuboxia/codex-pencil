#!/bin/bash
# Build from local Swift sources. No downloads, elevated privileges or credentials.
set -euo pipefail
umask 077
here="$(cd "$(dirname "$0")/.." && pwd -P)"
where="${CODEX_PENCIL_APP_DIR:-$HOME/Applications}"
name="Codex Pencil.app"
dest="$where/$name"
appID="io.github.xuboxia.codex-pencil"
cmd="${1:-open}"

fail() { printf '%s\n' "$*" >&2; exit 1; }
case "$cmd" in
  open|install|build|doctor|check|receive|finish) ;;
  *) fail "Usage: board.sh [open|install|build|doctor|check|receive|finish]" ;;
esac
if [[ "$cmd" == receive || "$cmd" == finish ]]; then
  uuid='^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$'
  [[ "${2:-}" =~ $uuid ]] || fail "Use the current local Claude Code session UUID."
  if [[ "$cmd" == receive ]]; then
    [[ "$#" == 2 ]] || fail "Usage: board.sh receive SESSION_UUID"
  else
    [[ "$#" == 3 && "${3:-}" =~ $uuid ]] || fail "Usage: board.sh finish SESSION_UUID RECEIPT_UUID"
  fi
fi
[[ "$(uname -s)" == Darwin ]] || fail "Codex Pencil needs a Mac with macOS 14 or later."
version="$(sw_vers -productVersion)"
[[ "${version%%.*}" -ge 14 ]] || fail "macOS 14 or later is required."
xcode-select -p >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1 ||
  fail "Install Apple's command line tools with xcode-select --install and try again."
[[ "$where" == /* ]] || fail "CODEX_PENCIL_APP_DIR must be an absolute path."
if [[ "$cmd" == check ]]; then
  plutil -lint "$here/assets/Info.plist"
  xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -typecheck "$here"/assets/Sources/*.swift
  echo 'Swift type check passed.'
  exit
fi
if [[ "$cmd" == build ]]; then
  [[ -n "${2:-}" && "$2" == /* ]] || fail "Use board.sh build /absolute/output/directory"
  where="$2"
  dest="$where/$name"
fi
if [[ -e "$dest" || -L "$dest" ]]; then
  [[ ! -L "$dest" && -d "$dest" ]] || fail "A different item exists at $dest."
  ident="$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$ident" == "$appID" ]] || fail "Refusing to replace an unrelated app at $dest."
fi

build_app() {
  mkdir -p "$where"
  tmp="$(mktemp -d "$where/.codex-pencil.XXXXXXXX")"
  trap 'if [[ -d "$tmp/previous" ]]; then echo "Previous version retained in $tmp/previous" >&2; else rm -rf "$tmp"; fi' EXIT
  local contents="$tmp/bundle/Contents"
  mkdir -p "$contents/MacOS"
  cp -X "$here/assets/Info.plist" "$contents/Info.plist"
  plutil -lint "$contents/Info.plist" >/dev/null
  xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
    "$here"/assets/Sources/*.swift -o "$contents/MacOS/CodexPencil"
  # Cloud-backed folders can attach Finder metadata to freshly made .app directories.
  for attribute in com.apple.FinderInfo com.apple.ResourceFork; do
    xattr -rd "$attribute" "$tmp/bundle" 2>/dev/null || true
  done
  codesign --force --sign - "$tmp/bundle"
  codesign --verify --strict "$tmp/bundle"
  if [[ -d "$dest" ]]; then
    mv "$dest" "$tmp/previous"
  fi
  if ! mv "$tmp/bundle" "$dest"; then
    if [[ -d "$tmp/previous" && ! -e "$dest" ]]; then mv "$tmp/previous" "$dest"; fi
    fail "Could not install Codex Pencil."
  fi
  if [[ -d "$tmp/previous" ]]; then rm -rf "$tmp/previous"; fi
  echo "Built $dest"
}

if [[ "$cmd" == receive || "$cmd" == finish ]]; then
  if [[ -e "$dest" ]]; then
    installed="$(plutil -extract CFBundleShortVersionString raw "$dest/Contents/Info.plist")"
    expected="$(plutil -extract CFBundleShortVersionString raw "$here/assets/Info.plist")"
    [[ "$installed" == "$expected" ]] || fail "Save your work, quit Codex Pencil and run board.sh install from the new skill."
  fi
fi
if [[ "$cmd" == build || "$cmd" == install || ! -x "$dest/Contents/MacOS/CodexPencil" ]]; then
  if [[ "$cmd" == receive || "$cmd" == finish ]]; then build_app >&2; else build_app; fi
fi
case "$cmd" in
  open) open "$dest" ;;
  receive)
    open "$dest" --args --claude
    exec "$dest/Contents/MacOS/CodexPencil" --receive "$2" ;;
  finish) exec "$dest/Contents/MacOS/CodexPencil" --finish "$2" "$3" ;;
  doctor) "$dest/Contents/MacOS/CodexPencil" --doctor ;;
esac
