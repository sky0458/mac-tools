#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
git diff --quiet HEAD --
version="$(plutil -extract CFBundleShortVersionString raw -o - Scripts/MacTools-Info.plist)"
build_number="$(plutil -extract CFBundleVersion raw -o - Scripts/MacTools-Info.plist)"
identity="$(plutil -extract CFBundleIdentifier raw -o - Scripts/MacTools-Info.plist)"
minimum_os="$(plutil -extract LSMinimumSystemVersion raw -o - Scripts/MacTools-Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
revision="$(git rev-parse HEAD)"
(cd dist && shasum -a 256 -c MacTools-macOS-arm64.sha256)

label="MacTools-$version"
source_archive="$label-source.tar.gz"
source_checksum="$label-source.sha256"
build_info="$label-build.txt"
staging="$(mktemp -d "dist/.$label.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT

git archive --format=tar.gz --prefix="$label/" --output="$staging/$source_archive" "$revision"
tar -tzf "$staging/$source_archive" > "$staging/files.txt"
for path in Package.swift LICENSE THIRD_PARTY_NOTICES.md VERIFYING.md Scripts/package-mac-tools.sh Scripts/create-acceptance-fixtures.py; do
    grep -Fxq "$label/$path" "$staging/files.txt"
done
(
    cd "$staging"
    shasum -a 256 "$source_archive" > "$source_checksum"
    shasum -a 256 -c "$source_checksum"
)

{
    printf 'Product %s\nBundle build %s\nBundle ID %s\nRevision %s\n' "$label" "$build_number" "$identity" "$revision"
    printf 'Architecture arm64\nMinimum macOS %s\nInput timing build %s\n' "$minimum_os" "${MAC_TOOLS_MEASURE_INPUT:-0}"
    if [[ "${MAC_TOOLS_NOTARIZE:-0}" == 1 ]]; then
        printf 'Distribution Developer ID Application, notarized by Apple\n'
    else
        printf 'Distribution Ad hoc signed CI candidate\n'
    fi
    if [[ -n "${GITHUB_RUN_ID:-}" ]]; then
        printf 'GitHub Actions %s/%s/actions/runs/%s\n' "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID"
    fi
    sw_vers
    xcodebuild -version
    xcrun swift --version
    cat dist/MacTools-macOS-arm64.sha256 "$staging/$source_checksum"
} > "$staging/$build_info"

for filename in "$source_archive" "$source_checksum" "$build_info"; do
    mv -f -- "$staging/$filename" "dist/$filename"
done
