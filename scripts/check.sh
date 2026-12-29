#!/bin/bash
# Ship arm64 only. Run the test suite natively on either Mac architecture. No Codex account or live session required.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "$*" >&2; exit 1; }
host="$(uname -m)"
[[ "$(uname -s)" == Darwin && ( "$host" == arm64 || "$host" == x86_64 ) ]] || fail "A Mac is required."
for tool in xcrun sw_vers python3 plutil codesign ditto shasum; do
    command -v "$tool" >/dev/null || fail "Missing tool: $tool"
done
os="$(sw_vers -productVersion)"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
[[ "${os%%.*}" -ge 26 && "${sdk%%.*}" -ge 26 ]] || fail "macOS 26+ and macOS SDK 26+ are required."
echo "macOS $os (host $host, target arm64), SDK $sdk"
xcrun --find lipo
xcrun swiftc --version
python3 --version

export AGENT_TREE_ARCH=arm64
export AGENT_TREE_LANGUAGE=en
export SWIFT_MODULECACHE_PATH="${SWIFT_MODULECACHE_PATH:-$PWD/build/.modules}"
bash build.sh
app="build/Agent Tree.app"
codesign --verify --strict "$app"
[[ "$(xcrun lipo -archs "$app/Contents/MacOS/AgentTree")" == arm64 ]] || fail "Unexpected app architecture."

work="$(mktemp -d "$PWD/build/.check.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
export CODEX_HOME="$work/codex"
mkdir "$CODEX_HOME"
smoke="$app/Contents/MacOS/AgentTree"
if [[ "$host" != arm64 ]]; then
    # The distributable cannot run on Intel. Build the identical sources for
    # this smoke test only and leave the temporary binary out of dist/.
    smoke="$work/AgentTree"
    xcrun swiftc -swift-version 5 -whole-module-optimization -Onone \
        -target "$host-apple-macosx26.0" -module-cache-path "$SWIFT_MODULECACHE_PATH" \
        -framework AppKit -framework SwiftUI -lsqlite3 ./*.swift -o "$smoke"
fi
"$smoke" --check-setup

swift_test() {
    local name="$1"
    shift
    echo "Testing $name"
    xcrun swiftc -swift-version 5 -Onone -target "$host-apple-macosx26.0" \
        -module-cache-path "$SWIFT_MODULECACHE_PATH" "$@" "tests/$name.swift" -o "$work/$name"
    "$work/$name"
}

ui=(Language.swift Models.swift Palette.swift Avatars.swift)
swift_test CanvasCheck Layout.swift
swift_test SetupCheckTests Language.swift SetupCheck.swift
swift_test PromptCheck "${ui[@]}" SetupCheck.swift Welcome.swift
AGENT_TREE_LANGUAGE=zh "$work/PromptCheck"
swift_test SidebarOrder "${ui[@]}" Sidebar.swift
swift_test TableHierarchy "${ui[@]}" Inspector.swift AgentTable.swift
python3 -B tests/store_test.py
