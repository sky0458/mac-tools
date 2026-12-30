#!/usr/bin/env bash
set -euo pipefail

sw_vers
architecture="$(uname -m)"
xcode_version="$(xcodebuild -version)"
swift_version="$(xcrun swift --version)"
printf '%s\n' "$architecture" "$xcode_version" "$swift_version"
test "$architecture" = arm64
test "$xcode_version" = $'Xcode 26.6\nBuild version 17F113'
grep -Eq 'Apple Swift version 6\.3\.3([[:space:]]|$)' <<< "$swift_version"
