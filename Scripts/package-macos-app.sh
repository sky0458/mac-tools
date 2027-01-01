#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    printf 'This script requires macOS and Xcode.\n' >&2
    exit 1
fi
if [[ $# -ne 3 || ! "$2" =~ ^[A-Za-z][A-Za-z0-9]*$ ]]; then
    printf 'Usage: bash Scripts/package-macos-app.sh PACKAGE_PATH PRODUCT INFO_PLIST\n' >&2
    exit 1
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
package="$repo_root/$1"
product="$2"
plist="$repo_root/$3"
output="$repo_root/dist"
archive_base="$product-macOS-arm64"
zip_name="$archive_base.zip"
checksum_name="$archive_base.sha256"

swift_build=(xcrun swift build --package-path "$package" --configuration release --arch arm64)
if [[ "$product" == MacTools && "${MAC_TOOLS_MEASURE_INPUT:-0}" == 1 ]]; then
    swift_build+=(-Xswiftc -DMAC_TOOLS_TAP_TIMING)
fi
"${swift_build[@]}" --product "$product" -j 2
bin_path="$("${swift_build[@]}" --show-bin-path)"

mkdir -p "$output"
staging="$(mktemp -d "$output/.$archive_base.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
app="$staging/$product.app"
mkdir -p "$app/Contents/MacOS"
install -m 0755 "$bin_path/$product" "$app/Contents/MacOS/$product"
install -m 0644 "$plist" "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
install -m 0644 "$repo_root/LICENSE" "$app/Contents/Resources/LICENSE"
install -m 0644 "$repo_root/THIRD_PARTY_NOTICES.md" "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"
ditto "$repo_root/LICENSES" "$app/Contents/Resources/LICENSES"
catalog_directory="$repo_root/Resources/$product"
if [[ -d "$catalog_directory" ]]; then
    for catalog in "$catalog_directory/"*.xcstrings; do
        xcrun xcstringstool compile --output-directory "$app/Contents/Resources" "$catalog"
    done
fi
if [[ "$product" == MacTools ]]; then
    install -m 0644 "$catalog_directory/MacTools.icns" "$app/Contents/Resources/MacTools.icns"
fi

plutil -lint "$app/Contents/Info.plist"
notarize=0
if [[ "$product" == MacTools && "${MAC_TOOLS_NOTARIZE:-0}" == 1 ]]; then
    notarize=1
    plutil -lint "$repo_root/Scripts/MacTools.entitlements"
    codesign --force --sign "$MAC_TOOLS_RELEASE_IDENTITY" --keychain "$MAC_TOOLS_RELEASE_KEYCHAIN" \
        --timestamp --options runtime --entitlements "$repo_root/Scripts/MacTools.entitlements" "$app"
else
    codesign --force --sign - --timestamp=none "$app"
fi
ditto -c -k --sequesterRsrc --keepParent "$app" "$staging/$zip_name"
if (( notarize )); then
    xcrun notarytool submit "$staging/$zip_name" --wait --output-format json \
        --key "$MAC_TOOLS_NOTARY_KEY_FILE" --key-id "$MAC_TOOLS_NOTARY_KEY_ID" --issuer "$MAC_TOOLS_NOTARY_ISSUER" \
        > "$staging/notary.json"
    status="$(jq -er '.status' "$staging/notary.json")"
    if [[ "$status" != Accepted ]]; then
        printf '::error::Apple notarization status %s\n' "$status" >&2
        exit 1
    fi
    xcrun stapler staple "$app"
    rm -- "$staging/$zip_name"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$staging/$zip_name"
fi
(
    cd "$staging"
    shasum -a 256 "$zip_name" > "$checksum_name"
    shasum -a 256 -c "$checksum_name"
)

ditto -x -k "$staging/$zip_name" "$staging/unpacked"
unpacked_app="$staging/unpacked/$product.app"
unpacked_executable="$unpacked_app/Contents/MacOS/$product"
codesign --verify --deep --strict "$unpacked_app"
if (( notarize )); then
    xcrun stapler validate "$unpacked_app"
    spctl --assess --type execute --verbose=2 "$unpacked_app"
fi
test -x "$unpacked_executable"
test "$(xcrun lipo -archs "$unpacked_executable")" = arm64
if [[ -d "$catalog_directory" ]]; then
    for language in en zh-Hans; do
        plutil -lint "$unpacked_app/Contents/Resources/$language.lproj/Localizable.strings" \
            "$unpacked_app/Contents/Resources/$language.lproj/InfoPlist.strings"
    done
fi
if [[ "$product" == MacTools ]]; then
    cmp "$catalog_directory/MacTools.icns" "$unpacked_app/Contents/Resources/MacTools.icns"
fi
build_info="$(xcrun vtool -show-build "$unpacked_executable")"
grep -Eq '^[[:space:]]*minos[[:space:]]+14\.0([[:space:]]|$)' <<< "$build_info"

# Keep staging on the same filesystem and publish only the verified files.
for filename in "$zip_name" "$checksum_name"; do
    if [[ -L "$output/$filename" || ( -e "$output/$filename" && ! -f "$output/$filename" ) ]]; then
        printf 'Cannot replace %s because it is not a regular file.\n' "$output/$filename" >&2
        exit 1
    fi
done
chmod 0644 "$staging/$zip_name" "$staging/$checksum_name"
mv -f -- "$staging/$zip_name" "$output/$zip_name"
mv -f -- "$staging/$checksum_name" "$output/$checksum_name"
printf 'Created %s and %s.\n' "$output/$zip_name" "$output/$checksum_name"
