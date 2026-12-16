#!/bin/zsh
# Optional rollback. Run only after disabling "登录时自动启动" and quitting the toolbox.
set -euo pipefail
umask 077
mode="${1:-restore}"
[[ "$mode" == --check || "$mode" == restore ]] || { print -u2 'Usage: restore-legacy.sh [--check]'; exit 2; }
label='local.uu-unic.switch'
domain="gui/$(/usr/bin/id -u)"
data="$HOME/Library/Application Support"
legacy="$data/UU-Unic"
modern="$data/CatToolbox"
backup="$modern/Migration/$label.plist"
agent="$HOME/Library/LaunchAgents/$label.plist"
toolbox='/Applications/Cat的工具箱.app'
function cat_rollback_fail() { print -u2 "$1"; exit 1; }
[[ -f "$backup" && ! -L "$backup" && -x "$legacy/UU-Unic" &&
   -s "$legacy/binding" ]] || cat_rollback_fail '旧版程序、通道绑定或备份缺失。'
[[ "$(/usr/bin/plutil -extract Label raw -o - "$backup")" == "$label" &&
   "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$backup")" == "$legacy/UU-Unic" &&
   "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$backup")" == run ]] ||
    cat_rollback_fail '备份与原来的独立程序不匹配。'
[[ ! -e "$agent" && ! -L "$agent" ]] || cat_rollback_fail '同名文件已经存在，未覆盖。'
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
    cat_rollback_fail '独立服务已经加载。'
fi
print '✓ 备份、程序和原通道绑定齐全'
if [[ "$mode" == --check ]]; then print '仅检查，未更改登录项。'; exit 0; fi
if [[ -e "$toolbox" ]]; then
    /usr/bin/codesign --verify --strict "$toolbox"
    [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$toolbox/Contents/Info.plist")" == local.fairycat.CatToolbox ]] ||
        cat_rollback_fail '应用标识不匹配。'
    facts=$("$toolbox/Contents/MacOS/CatToolbox" --status)
    loginState=$(/usr/bin/plutil -extract login raw -o - - <<< "$facts")
    [[ "$loginState" == notRegistered || "$loginState" == requiresApproval || "$loginState" == notFound ]] ||
        cat_rollback_fail '工具箱仍在登录时启动，未加载独立服务。'
    [[ "$(/usr/bin/plutil -extract runningInstances raw -o - - <<< "$facts")" == 0 ]] ||
        cat_rollback_fail '工具箱仍在运行，未启动独立服务。'
fi
if /usr/sbin/lsof -t "$legacy/switch.lock" >/dev/null 2>&1; then
    cat_rollback_fail '已有进程管理同步通道。'
fi
[[ ! -e "$legacy/paused-revision" && ! -e "$modern/Tools/clipboard/manual-pause.json" ]] ||
    cat_rollback_fail '存在待恢复的暂停，未切换。'
/bin/mkdir -p "$HOME/Library/LaunchAgents"
/bin/cp -pn "$backup" "$agent"
/usr/bin/cmp -s "$backup" "$agent" || cat_rollback_fail '登录项写入验证失败。'
if ! /bin/launchctl bootstrap "$domain" "$agent"; then
    if /usr/bin/cmp -s "$backup" "$agent"; then /bin/rm "$agent"; fi
    cat_rollback_fail '独立服务未能启动，备份仍在。'
fi
/bin/launchctl print "$domain/$label" >/dev/null
print '已恢复原来的 UU-Unic 独立服务。'
