#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then echo 'Orb.app must be built on macOS.' >&2; exit 1; fi
mode="${1:-native}"
case "$mode" in
  native) swift build -c release; bin="$(swift build -c release --show-bin-path)/Orb" ;;
  universal) swift build -c release --arch arm64 --arch x86_64; bin="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Orb" ;;
  *) echo 'Usage: scripts/package-macos.sh [native|universal]' >&2; exit 2 ;;
esac
[[ -x "$bin" ]] || { echo "Missing executable: $bin" >&2; exit 1; }
app="$PWD/dist/Orb.app"
mkdir -p dist
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Orb"
cp scripts/Info.plist "$app/Contents/Info.plist"
# Prefer a persistent Apple Development / Developer ID identity for TCC stability.
codesign --force --sign "${ORB_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built: $app"
echo "Install before granting permissions: ditto '$app' /Applications/Orb.app"
