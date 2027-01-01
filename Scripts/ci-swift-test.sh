#!/usr/bin/env bash
set -euo pipefail

log="$(mktemp)"
trap 'rm -f -- "$log"' EXIT

package="$1"
shift
status=0
xcrun swift test --package-path "$package" -j 2 "$@" >"$log" 2>&1 || status=$?
cat "$log"
if (( status != 0 )); then
    while IFS= read -r line; do
        printf '::error::%s\n' "${line//%/%25}"
    done < <(grep -m 12 'error:' "$log")
fi
exit "$status"
