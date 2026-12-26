#!/bin/bash
# Package only the signed app bundle and verify a fresh extraction before publishing.
set -euo pipefail
cd "$(dirname "$0")/.."

app="build/Agent Tree.app"
if [[ ! -d "$app" ]]; then AGENT_TREE_ARCH=arm64 bash build.sh; fi
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid app version." >&2; exit 1; }
cmp Info.plist "$app/Contents/Info.plist"
codesign --verify --strict "$app"
[[ "$(xcrun lipo -archs "$app/Contents/MacOS/AgentTree")" == arm64 ]] || {
    echo "Build the arm64 app before packaging." >&2
    exit 1
}

mkdir -p dist
work="$(mktemp -d "$PWD/dist/.package.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
zip="Agent-Tree-$version-Apple-Silicon.zip"
ditto -c -k --keepParent --norsrc --noextattr --noacl "$app" "$work/$zip"
python3 -IB - "$work/$zip" <<'PY'
import stat
import sys
import zipfile

root = "Agent Tree.app/"
prefix = root + "Contents/"
files = {prefix + name for name in ("Info.plist", "MacOS/AgentTree", "Resources/app.icns",
                                    "_CodeSignature/CodeResources")}
dirs = {root, prefix, prefix + "MacOS/", prefix + "Resources/", prefix + "_CodeSignature/"}
with zipfile.ZipFile(sys.argv[1]) as archive:
    names = archive.namelist()
    if len(set(names)) != len(names) or not files <= set(names) <= files | dirs:
        sys.exit("Unexpected or missing files in release archive")
    if any(stat.S_ISLNK(entry.external_attr >> 16) for entry in archive.infolist()):
        sys.exit("Links are not permitted in the app archive")
PY
ditto -x -k "$work/$zip" "$work/verified"
codesign --verify --strict "$work/verified/Agent Tree.app"
diff -qr "$app" "$work/verified/Agent Tree.app"
(
    cd "$work"
    shasum -a 256 "$zip" > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)
mv -f "$work/$zip" "$work/SHA256SUMS" dist/
echo "Created dist/$zip and dist/SHA256SUMS"
