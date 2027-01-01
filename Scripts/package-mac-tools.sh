#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ "${MAC_TOOLS_NOTARIZE:-0}" == 1 ]]; then
    exec bash "$script_dir/package-signed-mac-tools.sh"
fi
exec bash "$script_dir/package-macos-app.sh" . MacTools Scripts/MacTools-Info.plist
