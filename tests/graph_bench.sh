#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
out="$PWD/build/graph-bench"
mkdir -p "$out"
case "${1:-2.4}" in
  2.0) label=2.0; src="${LEGACY_SOURCE:-../original2}"; extra=("$src/Trackpad.swift");;
  2.1|2.2|2.4) label="${1:-2.4}"; src=.; extra=(Avatars.swift Palette.swift Language.swift);;
  *) echo "usage: $0 [2.0|2.1|2.2|2.4]" >&2; exit 2;;
esac
xcrun swiftc -swift-version 5 -whole-module-optimization -O \
    -target "$(uname -m)-apple-macosx26.0" -module-cache-path "${SWIFT_MODULECACHE_PATH:-$PWD/build/.modules}" \
    -framework AppKit -framework SwiftUI "$src"/{Models,Layout,Graph,Card}.swift "${extra[@]}" tests/GraphBench.swift -o "$out/graph-$label"
"$out/graph-$label" "$out/$label"
