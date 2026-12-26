#!/bin/bash
# Build only the views and their synthetic fixtures. No Codex store or app entry point.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d /private/tmp/agent-tree-artwork.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -swift-version 5 -whole-module-optimization -Onone \
    -target "$(uname -m)-apple-macosx26.0" -module-cache-path "${SWIFT_MODULECACHE_PATH:-$work/modules}" \
    -framework AppKit -framework SwiftUI \
    Language.swift Palette.swift Models.swift Avatars.swift Card.swift Layout.swift Graph.swift \
    Inspector.swift AgentTable.swift SetupCheck.swift Welcome.swift Artwork/Showcase.swift -o "$work/showcase"
mkdir -p docs/images
env -u CODEX_HOME AGENT_TREE_LANGUAGE=en "$work/showcase" -AppleLanguages '(en)' -AppleLocale en_US -appLanguage en
