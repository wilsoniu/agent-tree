#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
out="build/Agent Tree.app"
stage="$(mktemp -d "$PWD/build/.stage.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
bundle="$stage/Agent Tree.app"
resources="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$resources"
test -s AgentTree.swift
/usr/bin/plutil -lint Info.plist
cp Info.plist "$bundle/Contents/"
if [[ -f app.icns ]]; then cp app.icns "$resources/"; fi
xcrun swiftc -swift-version 5 -whole-module-optimization -O -num-threads 3 -file-prefix-map "$PWD=." \
    -target "${AGENT_TREE_ARCH:-$(uname -m)}-apple-macosx26.0" -module-cache-path "${SWIFT_MODULECACHE_PATH:-$PWD/build/.modules}" \
    -framework AppKit -framework SwiftUI -lsqlite3 \
    ./*.swift -o "$bundle/Contents/MacOS/AgentTree"
/usr/bin/codesign --force --sign - --timestamp=none "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
if [[ -e "$out" ]]; then mv "$out" "$stage/old.app"; fi
if ! mv "$bundle" "$out"; then
    [[ ! -d "$stage/old.app" ]] || mv "$stage/old.app" "$out"
    exit 1
fi
printf '%s\n' "$PWD/$out"
