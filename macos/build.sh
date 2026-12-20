#!/bin/bash
set -eu
cd "$(dirname "$0")"
out="${1:-$PWD/build}"
app="$out/Embr Voice.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
sips -s format icns ../embr_voice.ico --out "$app/Contents/Resources/Embr.icns" >/dev/null
swiftc -target arm64-apple-macos14.0 -module-cache-path "${SWIFT_CACHE:-${TMPDIR:-/tmp}/embr-swift-cache}" main.swift Cleanup.swift -o "$app/Contents/MacOS/EmbrVoice"
codesign --force -s - "$app"
codesign --verify --strict "$app"
