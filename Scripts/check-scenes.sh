#!/bin/zsh
# Live IOKit holds only. No power writes, display requests, notifications or network changes.
set -euo pipefail
cd "${0:A:h}/.."
function cat_scene_marker_clear() {
    local assertions
    assertions=$(/usr/bin/pmset -g assertions)
    [[ "$assertions" != *CatToolbox.Scenes.MC* ]]
}
cat_scene_marker_clear || { print -u2 "已有情景在运行，请退出情景后再测。"; exit 75; }
[[ "$(/usr/bin/pmset -g batt)" == *"AC Power"* ]] || { print -u2 "请接入电源后再测。"; exit 75; }
CAT_TEST_SCENES=1 /usr/bin/swift test --no-parallel --filter Scene
./Scripts/build.sh debug
tool="$PWD/Artifacts/Cat工具箱预览.app/Contents/MacOS/CatToolbox"
dest=$(/usr/bin/mktemp -d "$PWD/.build/scene-interruption.XXXXXX")
trap '/bin/rm -rf "$dest"' EXIT
cat_scene_marker_clear || { print -u2 "已有情景在运行，请退出情景后再测。"; exit 75; }
receipt="$dest/fixture/Tools/scenes/recovery.json"
"$tool" --fixture ready --render "$dest" --scene-interruption
[[ -s "$receipt" ]]
for retry in {1..20}; do
    if cat_scene_marker_clear; then break; fi
    /bin/sleep 0.1
done
cat_scene_marker_clear
"$tool" --fixture ready --render "$dest" --scene-interruption
[[ ! -e "$receipt" ]]
cat_scene_marker_clear
print '✓ 异常结束后系统已回收断言，第二个进程已核对恢复记录。'
