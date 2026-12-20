#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || "$1" != *.app || "$2" != *.ipa ]]; then
    echo "Usage: $0 <iPhone device .app> <output .ipa>" >&2
    exit 2
fi

app="$1"
output="$2"
executable="$(plutil -extract CFBundleExecutable raw -o - "$app/Info.plist")"
test -x "$app/$executable"
if ! xcrun vtool -show-build "$app/$executable" | grep -Eq '^[[:space:]]*platform[[:space:]]+IOS[[:space:]]*$'; then
    echo "An IPA requires a device build from the iphoneos SDK." >&2
    exit 1
fi

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/Payload" "$(dirname "$output")"
ditto "$app" "$scratch/Payload/$(basename "$app")"
ditto -c -k --keepParent "$scratch/Payload" "$output"
unzip -tq "$output"
