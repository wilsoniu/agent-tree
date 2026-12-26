#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -module-cache-path "${SWIFT_MODULE_CACHE:-$tmp/SwiftModules}" Icon.swift -o "$tmp/render-icon"
"$tmp/render-icon"
