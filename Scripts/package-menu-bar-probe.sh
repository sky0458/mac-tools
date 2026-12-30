#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$script_dir/package-macos-app.sh" \
    Probes/MenuBarCapability MenuBarProbe Scripts/MenuBarProbe-Info.plist
