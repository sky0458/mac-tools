#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin || $# -ne 2 ]]; then
    printf 'Usage on macOS: bash Scripts/sample-macos-process.sh PID SECONDS\n' >&2
    exit 2
fi

directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
staging="$(mktemp -d)"
trap 'rm -rf -- "$staging"' EXIT
xcrun clang -std=c11 -O2 -Wall -Wextra -Werror "$directory/macos-process-usage.c" -o "$staging/process-usage"
"$staging/process-usage" "$@"
