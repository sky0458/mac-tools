#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    printf 'This script requires macOS and Xcode.\n' >&2
    exit 1
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
package="$repo_root/Probes/MenuBarCapability"
output="$repo_root/dist"
staging="$(mktemp -d "${TMPDIR:-/tmp}/menu-bar-probe-package.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT

app="$staging/MenuBarProbe.app"
executable="$app/Contents/MacOS/MenuBarProbe"
zip_name="MenuBarProbe-macOS-arm64.zip"
checksum_name="MenuBarProbe-macOS-arm64.sha256"

xcrun swift build --package-path "$package" --configuration release --arch arm64 \
    --product MenuBarProbe -j 2
bin_path="$(xcrun swift build --package-path "$package" --configuration release --arch arm64 --show-bin-path)"
mkdir -p "$app/Contents/MacOS"
install -m 0755 "$bin_path/MenuBarProbe" "$executable"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>io.github.sky0458.macutilitysuite.menu-bar-probe</string>
    <key>CFBundleName</key>
    <string>MenuBarProbe</string>
    <key>CFBundleDisplayName</key>
    <string>菜单栏能力样机</string>
    <key>CFBundleExecutable</key>
    <string>MenuBarProbe</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.0.2</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$staging/$zip_name"
(
    cd "$staging"
    shasum -a 256 "$zip_name" > "$checksum_name"
    shasum -a 256 -c "$checksum_name"
)

ditto -x -k "$staging/$zip_name" "$staging/unpacked"
unpacked_app="$staging/unpacked/MenuBarProbe.app"
unpacked_executable="$unpacked_app/Contents/MacOS/MenuBarProbe"
codesign --verify --deep --strict "$unpacked_app"
test -x "$unpacked_executable"
test "$(xcrun lipo -archs "$unpacked_executable")" = arm64
xcrun vtool -show-build "$unpacked_executable" | grep -Eq '^[[:space:]]*minos[[:space:]]+14\.0([[:space:]]|$)'

mkdir -p "$output"
install -m 0644 "$staging/$zip_name" "$output/$zip_name"
install -m 0644 "$staging/$checksum_name" "$output/$checksum_name"
printf 'Created %s and %s.\n' "$output/$zip_name" "$output/$checksum_name"
