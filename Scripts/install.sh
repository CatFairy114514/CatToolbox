#!/bin/zsh
# Install this user's signed local build and retire only the matching legacy LaunchAgent.
set -euo pipefail
cd "${0:A:h}/.."
case "${1:-}" in
  '') ./Scripts/build.sh release ;;
  --skip-build) ;;
  *) print -u2 'Usage: Scripts/install.sh [--skip-build]'; exit 2 ;;
esac
label=local.uu-unic.switch
bundleID=local.fairycat.CatToolbox
domain="gui/$(/usr/bin/id -u)"
support="$HOME/Library/Application Support"
migrationDir="$support/CatToolbox/Migration"
agent="$HOME/Library/LaunchAgents/$label.plist"
backup="$migrationDir/$label.plist"
program="$support/UU-Unic/UU-Unic"
sourceApp="$PWD/Artifacts/Cat的工具箱.app"
target="/Applications/Cat的工具箱.app"
bin="$target/Contents/MacOS/CatToolbox"
function verify_cat_bundle() {
    [[ ! -L "$1" && -x "$1/Contents/MacOS/CatToolbox" &&
       "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist")" == "$bundleID" ]] ||
        { print -u2 "无法确认应用身份，已停止安装。"; return 1; }
    /usr/bin/codesign --verify --strict "$1"
}
function cat_installed_pid() {
    # Read the entire process list. An early exit can leave ps with SIGPIPE under pipefail.
    /bin/ps -ax -o uid=,pid=,comm= | /usr/bin/awk -v app="$bin" -v uid="$UID" '$1 == uid && $3 == app && !found {print $2; found=1}'
}
function cat_legacy_loaded() {
    /bin/launchctl print "$domain/$label" >/dev/null 2>&1
}
function cat_require_update_idle() {
    local facts power
    power=$(/usr/bin/pmset -g assertions)
    if [[ "$power" == *CatToolbox.Scenes.MC* || -e "$support/CatToolbox/Tools/scenes/recovery.json" ]]; then
        print -u2 '情景模式正在运行或仍有待核对的设置。请先切回日常工作并完成恢复，再更新。'
        return 75
    fi
    if [[ "$power" == *CatToolbox.ScreenOff* || "$power" == *CatToolbox.DisplayAwake* ]]; then
        print -u2 '工具箱正在守护熄屏任务或保持屏幕常亮，待本次结束后再更新。'
        return 75
    fi
    facts=$("$stage/new.app/Contents/MacOS/CatToolbox" --status --check-update-idle)
    if [[ "$(/usr/bin/plutil -extract updateIdle raw -o - - <<< "$facts")" != true ||
          -e "$support/CatToolbox/Tools/clipboard/manual-pause.json" || -e "$support/UU-Unic/paused-revision" ]]; then
        print -u2 '有远控、待恢复的暂停或状态尚未确认。当前工具箱继续运行，空闲后再更新。'
        return 75
    fi
}
# Serialize swaps when multiple local builds are in progress. The OS releases the lock on exit.
(umask 077; /bin/mkdir -p "$migrationDir"; : >> "$migrationDir/installer.lock")
zmodload zsh/system
integer installLockFD
zsystem flock -t 30 -f installLockFD "$migrationDir/installer.lock" || {
    print -u2 '另一次工具箱安装仍在进行，当前应用保持不变。'; exit 1
}
verify_cat_bundle "$sourceApp"
source Scripts/release-signing.sh
source Scripts/campus-vault.sh
source Scripts/network-order.sh
verify_cat_release_identity "$sourceApp"
verify_cat_vault_update "$sourceApp"
verify_cat_network_service "$sourceApp"
if [[ -e "$target" || -L "$target" ]]; then verify_cat_bundle "$target"; fi
if [[ -e "$agent" || -L "$agent" ]]; then
    if [[ -L "$agent" || "$(/usr/bin/plutil -extract Label raw -o - "$agent")" != "$label" ||
        "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$agent")" != "$program" ||
        "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$agent")" != run ]]; then
        print -u2 '旧登录项与本机工具不匹配，未改动。'; exit 1
    fi
    if [[ -e "$backup" ]] && ! /usr/bin/cmp -s "$agent" "$backup"; then
        print -u2 '旧登录项与备份不同，已保留两份配置。'; exit 1
    fi
elif cat_legacy_loaded; then
    print -u2 '发现来源不明的同名服务，未改动。'; exit 1
fi
stage=$(/usr/bin/mktemp -d "/Applications/.CatToolbox.XXXXXXXX")
migrated=0
unloaded=0
installed=0
previous=0
relaunch=0
success=0
function cat_install_cleanup() {
    local rc=$?
    trap - EXIT
    set +e
    if (( ! success )); then
        if [[ -z "$(cat_installed_pid)" ]]; then
            if (( installed )); then /bin/mv "$target" "$stage/failed.app"; fi
            if (( previous )); then /bin/mv "$stage/previous.app" "$target"; fi
            if (( migrated )); then /bin/cp -p "$backup" "$agent"; fi
            if (( unloaded )) && ! cat_legacy_loaded; then /bin/launchctl bootstrap "$domain" "$agent"; fi
            if (( relaunch )) && [[ -x "$bin" ]]; then /usr/bin/open -g "$target"; fi
        fi
        print -u2 '安装未完成。已保留迁移备份和当前配置。'
    fi
    if (( success )) || [[ ! -e "$stage/previous.app" ]]; then /bin/rm -rf "$stage"; fi
    exit "$rc"
}
trap cat_install_cleanup EXIT
/usr/bin/ditto "$sourceApp" "$stage/new.app"
verify_cat_bundle "$stage/new.app"
verify_cat_release_identity "$stage/new.app"
verify_cat_vault_update "$stage/new.app"
verify_cat_network_service "$stage/new.app"
if [[ -e "$target" ]]; then
    verify_cat_release_continuity "$target" "$stage/new.app"
    cat_require_update_idle
    archive="$migrationDir/previous-$(date +%Y%m%d-%H%M%S).zip"
    [[ ! -e "$archive" && ! -L "$archive" ]] || { print -u2 '备份已存在，保留原件。'; exit 1; }
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$target" "$stage/previous.zip"
    /usr/bin/ditto -x -k "$stage/previous.zip" "$stage/check"
    verify_cat_bundle "$stage/check/Cat的工具箱.app"
    /usr/bin/cmp "$bin" "$stage/check/Cat的工具箱.app/Contents/MacOS/CatToolbox"
    /bin/mv "$stage/previous.zip" "$archive"
    print "已核验并保留旧版 $archive"
    pid="$(cat_installed_pid)"
    cat_require_update_idle
    if [[ -n "$pid" ]]; then
        [[ "$pid" == "$(cat_installed_pid)" ]] || { print -u2 '旧版进程已变化，取消替换。'; exit 1; }
        # Signal only the executable of our verified installed bundle, never other apps.
        relaunch=1
        /bin/kill -TERM "$pid"
        for i in {1..100}; do
            if ! /bin/kill -0 "$pid" 2>/dev/null; then break; fi
            /bin/sleep 0.1
        done
        if [[ -n "$(cat_installed_pid)" ]]; then print -u2 '现有工具箱还在退出。'; exit 1; fi
    fi
    /bin/mv "$target" "$stage/previous.app"
    previous=1
fi
/bin/mv "$stage/new.app" "$target"
installed=1
verify_cat_bundle "$target"
if [[ -f "$agent" ]]; then
    if [[ ! -e "$backup" ]]; then /bin/cp -p "$agent" "$backup"; fi
    /usr/bin/cmp -s "$backup" "$agent"
    if cat_legacy_loaded; then
        /bin/launchctl bootout "$domain/$label"
        unloaded=1
    fi
    /bin/mv "$agent" "$stage/legacy.plist"
    migrated=1
fi
/usr/bin/open -g "$target"
for i in {1..75}; do
    pid="$(cat_installed_pid)"
    if [[ -n "$pid" && -e "$support/CatToolbox/instance.lock" ]]; then
        if /usr/sbin/lsof -a -p "$pid" -t "$support/UU-Unic/switch.lock" >/dev/null 2>&1; then break; fi
    fi
    /bin/sleep 0.12
done
if [[ -z "$pid" ]] || ! /bin/kill -0 "$pid" 2>/dev/null; then exit 1; fi
if ! /usr/sbin/lsof -a -p "$pid" -t "$support/UU-Unic/switch.lock" >/dev/null 2>&1; then
    print -u2 '应用已打开，未能确认剪贴板工具持有运行锁。'
    exit 1
fi
success=1
print "已启动 $target  ·  PID $pid"
if (( migrated )); then print "旧登录项归档于 $backup"; fi
"$bin" --status
