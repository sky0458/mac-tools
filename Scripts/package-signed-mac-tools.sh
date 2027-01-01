#!/usr/bin/env bash
set -euo pipefail
set +x
umask 077

if [[ "${MAC_TOOLS_MEASURE_INPUT:-0}" == 1 ]]; then
    printf 'Choose the normal build for Developer ID signing.\n' >&2
    exit 2
fi

missing=0
for setting in MAC_TOOLS_DEVELOPER_P12 MAC_TOOLS_NOTARY_KEY MAC_TOOLS_NOTARY_KEY_ID MAC_TOOLS_NOTARY_ISSUER; do
    if [[ -z "${!setting:-}" ]]; then
        printf '::error::Missing release secret %s\n' "$setting" >&2
        missing=1
    fi
done
if (( missing )); then exit 2; fi
if [[ "$(uname -s)" != Darwin ]]; then
    printf 'Developer ID packaging requires macOS and Xcode.\n' >&2
    exit 2
fi

directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
staging="$(mktemp -d)"
keychain="$staging/release-signing.keychain-db"
cleanup() {
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    rm -rf -- "$staging"
}
trap cleanup EXIT

printf '%s' "$MAC_TOOLS_DEVELOPER_P12" | base64 -D > "$staging/developer.p12"
printf '%s' "$MAC_TOOLS_NOTARY_KEY" | base64 -D > "$staging/notary.p8"
keychain_password="$(openssl rand -hex 24)"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$staging/developer.p12" -k "$keychain" -f pkcs12 \
    -P "${MAC_TOOLS_DEVELOPER_P12_PASSWORD:-}" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null

identity="$(security find-identity -v -p codesigning "$keychain" | awk '/"Developer ID Application:/ {print $2}')"
if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
    printf '::error::The signing keychain must contain one valid Developer ID Application identity.\n' >&2
    exit 2
fi

unset MAC_TOOLS_DEVELOPER_P12 MAC_TOOLS_DEVELOPER_P12_PASSWORD MAC_TOOLS_NOTARY_KEY
export MAC_TOOLS_NOTARIZE=1
export MAC_TOOLS_RELEASE_KEYCHAIN="$keychain"
export MAC_TOOLS_RELEASE_IDENTITY="$identity"
export MAC_TOOLS_NOTARY_KEY_FILE="$staging/notary.p8"
bash "$directory/package-macos-app.sh" . MacTools Scripts/MacTools-Info.plist
