#!/bin/zsh
# Explicit visual regression on a logged-in Mac. Capture only the non-activating
# fixture's own window, including its synthetic wallpaper. Never fall back to a display.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
case "${1:-}" in
    '') ./Scripts/build.sh debug ;;
    --skip-build) ;;
    *) print -u2 'Usage: Scripts/preview-glass.sh [--skip-build]'; exit 2 ;;
esac
tool="$PWD/Artifacts/Cat工具箱预览.app/Contents/MacOS/CatToolbox"
[[ -x "$tool" ]] || { print -u2 '请先构建预览版。'; exit 1; }
out="$PWD/.build/InterfacePreview/glass"
mkdir -p "$out"
work=$(/usr/bin/mktemp -d "$out/fixture.XXXXXXXX")
trap '/bin/rm -rf "$work"' EXIT

function capture_toolbox_glass() {
    local label="$1"
    shift
    local folder="$work/$label" worker window_id attempt
    mkdir "$folder"
    "$tool" --fixture remote-server --render "$folder" --glass-fixture "$@" > "$folder/log" 2>&1 &
    worker=$!
    for attempt in {1..200}; do
        [[ -s "$folder/preview-window" ]] && break
        /bin/sleep 0.04
    done
    [[ -s "$folder/preview-window" ]] || { cat "$folder/log" >&2; return 1; }
    window_id=$(<"$folder/preview-window")
    [[ "$window_id" == <-> && "$window_id" -gt 0 && "$(/bin/ps -p "$worker" -o comm=)" == "$tool" ]] || return 1
    if ! /usr/sbin/screencapture -x -o -l"$window_id" "$folder/panel.png"; then
        touch "$folder/complete"
        wait "$worker" || true
        return 1
    fi
    touch "$folder/complete"
    wait "$worker"
    [[ -s "$folder/panel.png" ]]
    mv "$folder/panel.png" "$out/liquid-$label.png"
    print "$out/liquid-$label.png"
}
capture_toolbox_glass dark
capture_toolbox_glass light --light
capture_toolbox_glass green --green
capture_toolbox_glass expanded --expanded
capture_toolbox_glass short --short
/usr/bin/swift Developer/CheckGlassGaps.swift "$out/liquid-green.png"
