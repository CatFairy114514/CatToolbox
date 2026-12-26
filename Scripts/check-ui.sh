#!/bin/zsh
# Exercise the actual window shell using isolated fixture data, without capturing the desktop.
set -euo pipefail
cd "${0:A:h}/.."
out="${CAT_UI_OUTPUT:-$PWD/.build/InterfacePreview}"
mkdir -p "$out"
./Scripts/build.sh debug
tool="$PWD/Artifacts/Cat工具箱预览.app/Contents/MacOS/CatToolbox"
if "$tool" --check-network-service; then
    print -u2 '预览版不应能启用正式选路服务。'
    exit 1
fi
function render_cat_fixture() {
    local fixture="$1"
    shift
    local dest="$out/$fixture"
    mkdir -p "$dest"
    if ! "$tool" --fixture "$fixture" --render "$dest" "$@" > "$dest/check.log" 2>&1; then
        cat "$dest/check.log" >&2
        return 1
    fi
    for page in dashboard main settings events panel tool-campus tool-network tool-awake tool-resources tool-scenes; do
        for mode in light dark; do
            [[ -s "$dest/$page-$mode.png" ]] || { print -u2 "Missing $fixture $page $mode"; return 1; }
        done
    done
    print "✓ $fixture"
}
for check in sidebar panes motion dashboard monitor sheets quick-lines controls scenes; do
    dir="$out/check-$check"
    mkdir -p "$dir"
    scenario=ready
    if [[ "$check" == controls ]]; then scenario=controls; fi
    if [[ "$check" == scenes ]]; then scenario=scenes; fi
    if [[ "$check" == monitor ]]; then scenario=remote-server; fi
    if [[ "$check" == sheets ]]; then scenario=watch-urgent; fi
    if ! "$tool" --fixture "$scenario" --render "$dir" "--check-$check" > "$dir/check.log" 2>&1; then
        cat "$dir/check.log" >&2
        exit 1
    fi
    grep ' OK' "$dir/check.log"
done
[[ -s "$out/check-controls/expanded-hold-light.png" ]]
for image in quick-lid-light quick-lid-dark quick-lid-timer-dark; do
    [[ -s "$out/check-controls/$image.png" ]]
done
[[ -s "$out/check-panes/access-approval.png" && -s "$out/check-panes/access-enabled.png" ]]
if [[ "${CAT_TEST_DASHBOARD:-0}" == 1 ]]; then
    dir="$out/check-live-preview"
    mkdir -p "$dir"
    if ! "$tool" --render "$dir" --check-live-preview > "$dir/check.log" 2>&1; then
        cat "$dir/check.log" >&2
        exit 1
    fi
    grep ' OK' "$dir/check.log"
fi
for page in account history incident; do
    [[ -s "$out/check-sheets/$page-light.png" && -s "$out/check-sheets/$page-dark.png" ]]
done
for style in light dark desktop laptop compact short portrait narrow privacy compare rail-threshold portrait-threshold landscape-threshold normal; do
    [[ -s "$out/check-monitor/monitor-$style.png" ]]
done
for chart in embedded equipment equipment-dark overview interface cores core cpu gpu memory swap io pinned paused detail-wide detail-narrow; do
    [[ -s "$out/check-dashboard/dashboard-$chart.png" ]]
done
[[ -s "$out/check-panes/lid-enabled.png" ]]
[[ -s "$out/check-panes/sidebar-screen-off.png" ]]
for scenario in controls controls-expanded; do
    dir="$out/$scenario"
    mkdir -p "$dir"
    "$tool" --fixture "$scenario" --render "$dir" --panel-only > "$dir/check.log" 2>&1
    for style in light dark; do
        for page in panel short-panel solid-panel; do
            [[ -s "$dir/$page-$style.png" ]] || { print -u2 "Missing $scenario $page $style"; exit 1; }
        done
    done
    print "✓ $scenario"
done
for scenario in dashboard-limited dashboard-empty dashboard-paused; do
    dir="$out/$scenario"
    mkdir -p "$dir"
    "$tool" --fixture "$scenario" --render "$dir" --dashboard-only > "$dir/check.log" 2>&1
    for style in light dark; do
        [[ -s "$dir/dashboard-$style.png" && -s "$dir/narrow-dashboard-$style.png" ]]
    done
    print "✓ $scenario"
done
render_cat_fixture ready --check-layout
for toolID in dashboard campus network awake resources scenes clipboard activity settings; do
    for style in light dark; do
        [[ -s "$out/ready/narrow-$toolID-$style.png" ]] || { print -u2 "Missing narrow $toolID $style"; exit 1; }
    done
done
grep -m 1 '^chrome ' "$out/ready/check.log"
count=$(grep -c '^layout .* OK$' "$out/ready/check.log")
[[ "$count" == 44 ]] || { print -u2 "Expected 44 native layouts, got $count"; exit 1; }
print "✓ $count 个原生窗口布局"
for scenario in empty manual paused controlled missing few many long network-idle campus-online phone partial login awake clock lid scenes scenes-outage scenes-error scenes-recovery watch-protected; do
    render_cat_fixture "$scenario"
done
for scenario in watch-normal watch-urgent watch-limited; do
    render_cat_fixture "$scenario" --check-layout
    [[ "$(grep -c '^layout .* OK$' "$out/$scenario/check.log")" == 44 ]]
    for style in light dark; do
        [[ -s "$out/$scenario/watch-panel-$style.png" ]] || { print -u2 "Missing $scenario $style panel"; exit 1; }
    done
done
for style in light dark; do
    [[ -s "$out/watch-urgent/incident-$style.png" ]] || { print -u2 "Missing watch incident $style"; exit 1; }
done
print "预览目录  $out"
