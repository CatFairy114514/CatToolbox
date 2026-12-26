#!/bin/zsh
# Paired, opt-in measurements. No installed preferences or incident history are used.
set -euo pipefail
cd "${0:A:h}/.."
case "${1:-}" in
    ''|--smoke|--lifecycle) ;;
    *) print -u2 'Usage: Scripts/measure-resources.sh [--smoke|--lifecycle]'; exit 2 ;;
esac
./Scripts/build.sh release
source Scripts/release-signing.sh
source Scripts/campus-vault.sh
[[ "$catSigningIdentity" != - ]] || { print -u2 "请使用本机正式签名。"; exit 1; }
work=$(/usr/bin/mktemp -d "$PWD/.build/watch-lab.XXXXXXXX")
scratch="$PWD/.build/watch-lab-build"
print "测量目录  $work"
watchBuildArgs=(-c release -j 5 --scratch-path "$scratch" -Xswiftc -DRESOURCE_LAB)
if ! /usr/bin/swift build "${watchBuildArgs[@]}" --product CatToolbox >"$work/build.log" 2>&1; then
    /usr/bin/tail -30 "$work/build.log"
    exit 1
fi
bin=$(/usr/bin/swift build "${watchBuildArgs[@]}" --show-bin-path)
app="$work/Cat的工具箱.app"
exe="$app/Contents/MacOS/CatToolbox"
/usr/bin/ditto "Artifacts/Cat的工具箱.app" "$app"
/bin/cp "$bin/CatToolbox" "$exe"
/usr/bin/codesign --force --options runtime --sign "$catSigningIdentity" --timestamp=none "$app"
verify_cat_release_identity "$app"
verify_cat_vault_update "$app"
/usr/bin/codesign --verify --strict --deep "$app"
"$exe" --watch-lab permission | /usr/bin/tee "$work/access.log"
"$exe" --watch-lab smoke > "$work/smoke.json"
/usr/bin/python3 -c 'import sys,json; r=json.load(open(sys.argv[1])); assert len(r)>=2 and r[-1]["diskValid"] and r[-1]["samples"]>=1' "$work/smoke.json"
if [[ "${1:-}" == --smoke ]]; then print "✓ 已验证采样、发布签名及计数器"; exit 0; fi
if [[ "${1:-}" == --lifecycle ]]; then
    "$exe" --watch-lab first-launch | /usr/bin/tee "$work/lifecycle.log"
    "$exe" --watch-lab relaunch | /usr/bin/tee -a "$work/lifecycle.log"
    "$exe" --watch-lab lifecycle | /usr/bin/tee -a "$work/lifecycle.log"
    exit 0
fi
# Parse the two launches and both waits as one unit. A change to this file during
# the 30-minute run must not cause zsh to execute trailing lines a second time.
function measure_cat_watch_pair() {
    print "开始预热和对照测量  $(date)"
    "$exe" --watch-lab off > "$work/off.json" &
    local off_pid=$!
    "$exe" --watch-lab on > "$work/on.json" &
    local on_pid=$!
    print "测量进程  $off_pid  $on_pid"
    local off_rc=0 on_rc=0
    wait "$off_pid" || off_rc=$?
    wait "$on_pid" || on_rc=$?
    (( off_rc == 0 && on_rc == 0 )) || exit 1
    print "测量结束  $(date)"
    /usr/bin/python3 -I -B Developer/WatchComparison.py "$work" | /usr/bin/tee "$work/comparison.txt"
}
measure_cat_watch_pair
exit 0
