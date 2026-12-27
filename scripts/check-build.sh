#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "The native build check requires macOS and Apple's Swift toolchain."
  exit 1
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
bash -n Kur.command
plutil -lint Info.plist
for asset in walk0 walk1 walk2 walk3 loaf curl belly side stretch sit meow dangle jumpCrouch jumpAir jumpLand yawnHalf yawnWide bite swat yarn icon; do
  test -s "Assets/$asset.png"
done
test -s Assets/meow.wav
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macosx13.0" \
  -framework AppKit -framework CoreGraphics -framework ServiceManagement \
  Bucky.swift -o "$TMP/Bucky"
test -x "$TMP/Bucky"
echo "Bucky native compile check passed."
