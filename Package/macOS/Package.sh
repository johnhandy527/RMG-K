#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
    echo "Usage: $0 <directory containing RMG-K.app> <output ZIP>" >&2
    exit 2
fi

app="$1/RMG-K.app"
output="$2"
contents="$app/Contents"
executable="$contents/MacOS/RMG-K"
data="$contents/Resources/Data"
test -x "$executable"
test -f "$data/mupen64plus.ini"
test -f "$data/GLideN64.custom.ini"
test -f "$data/font.ttf"
test -f "$data/gamecontrollerdb.txt"
test -f "$data/InputProfileDB.json"
test -f "$data/Translations/rmg_ja_JP.qm"
test -f "$contents/PlugIns/Core/libmupen64plus.dylib"
test -f "$contents/PlugIns/Plugin/GFX/mupen64plus-video-GLideN64.dylib"
test -f "$contents/PlugIns/Plugin/RSP/mupen64plus-rsp-hle.dylib"
test -f "$contents/PlugIns/Plugin/Audio/RMG-Audio.dylib"
test -f "$contents/PlugIns/Plugin/Input/RMG-Input.dylib"
plutil -lint "$contents/Info.plist"

# Tell macdeployqt about libraries that are loaded by filename at runtime.
deploy_args=()
while IFS= read -r -d '' file; do
    install_name_tool -id "@rpath/$(basename "$file")" "$file"
    deploy_args+=("-executable=$file")
done < <(find "$contents/PlugIns" "$contents/Frameworks" -name '*.dylib' -type f -print0)
"${MACDEPLOYQT:-macdeployqt}" "$app" "${deploy_args[@]}" -no-codesign -always-overwrite

# macdeployqt can copy Homebrew dylibs with their original install IDs. Those
# IDs are metadata rather than dependencies, but normalize them before audit.
while IFS= read -r -d '' file; do
    install_name_tool -id "@rpath/$(basename "$file")" "$file"
done < <(find "$contents/Frameworks" -name '*.dylib' -type f -print0)

# A package that needs Homebrew or a build directory is unusable on another Mac.
while IFS= read -r -d '' file; do
    if file -b "$file" | grep -q '^Mach-O'; then
        # otool -L lists a dylib or framework's own install ID first. That
        # identifier does not load a library and need not be a bundle path.
        self_id="$(otool -D "$file" 2>/dev/null | sed -n '2p')" || self_id=""
        self_id="${self_id#"${self_id%%[![:space:]]*}"}"
        otool -L "$file" | tail -n +2 | while IFS= read -r dependency; do
            dependency="${dependency% (compatibility version*}"
            dependency="${dependency#"${dependency%%[![:space:]]*}"}"
            if [[ -n "$self_id" && "$dependency" == "$self_id" ]]; then
                continue
            fi
            case "$dependency" in
                @* | /System/Library/* | /usr/lib/*) ;;
                *) echo "$file uses an external library: $dependency" >&2; exit 1 ;;
            esac
        done
    fi
done < <(find "$contents" -type f -print0)

# The probe uses an ad hoc signature; distribution requires a Developer ID
# signature and notarization.
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/home" "$scratch/relocated"
ditto "$app" "$scratch/relocated/RMG-K.app"
(
    cd "$scratch"
    env -u DYLD_LIBRARY_PATH -u DYLD_FALLBACK_LIBRARY_PATH -u QT_PLUGIN_PATH \
        HOME="$scratch/home" "$scratch/relocated/RMG-K.app/Contents/MacOS/RMG-K" --probe-bundle
)

mkdir -p "$(dirname "$output")"
ditto -c -k --keepParent "$app" "$output"
