#!/bin/zsh
# Exercise the actual window shell using isolated fixture data, without capturing the desktop.
set -euo pipefail
cd "${0:A:h}/.."
out="$PWD/.build/InterfacePreview"
mkdir -p "$out"
./Scripts/build.sh debug
tool="$PWD/Artifacts/Cat工具箱预览.app/Contents/MacOS/CatToolbox"
function render_cat_fixture() {
    local fixture="$1"
    shift
    local dest="$out/$fixture"
    mkdir -p "$dest"
    if ! "$tool" --fixture "$fixture" --render "$dest" "$@" > "$dest/check.log" 2>&1; then
        cat "$dest/check.log" >&2
        return 1
    fi
    for page in main settings events panel; do
        for mode in light dark; do
            [[ -s "$dest/$page-$mode.png" ]] || { print -u2 "Missing $fixture $page $mode"; return 1; }
        done
    done
    print "✓ $fixture"
}
render_cat_fixture ready --check-layout
grep -m 1 '^chrome ' "$out/ready/check.log"
count=$(grep -c '^layout .* OK$' "$out/ready/check.log")
[[ "$count" == 16 ]] || { print -u2 "Expected 16 native layouts, got $count"; exit 1; }
print "✓ $count 个原生窗口布局"
for scenario in empty manual controlled missing few many long; do
    render_cat_fixture "$scenario"
done
print "预览目录  $out"
