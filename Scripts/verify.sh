#!/bin/zsh
# Read-only health check. Do not display device names, IDs or clipboard data.
set -euo pipefail
app='/Applications/Cat的工具箱.app'
bin="$app/Contents/MacOS/CatToolbox"
data="$HOME/Library/Application Support"
service="gui/$(/usr/bin/id -u)/local.uu-unic.switch"
if [[ ! -x "$bin" || -L "$app" ||
      "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" != local.fairycat.CatToolbox ]]; then
    print -u2 '应用位置或标识不匹配。'; exit 1
fi
/usr/bin/codesign --verify --strict "$app"
source "${0:A:h}/release-signing.sh"
verify_cat_release_identity "$app"
source "${0:A:h}/campus-vault.sh"
if [[ -e "$app/Contents/MacOS/CatNetworkOrder" || -e "$app/Contents/Library/LaunchDaemons/local.fairycat.CatToolbox.NetworkOrder.plist" ]]; then
    (
        cd "${0:A:h}/.."
        source Scripts/network-order.sh
        verify_cat_network_service "$app"
    )
    "$bin" --check-network-service
    print '✓ 按需选路服务签名和配置有效'
fi
if [[ -e "$app/$catVaultRel" ]]; then
    verify_cat_vault "$app/$catVaultRel" "$catVaultID"
    print '✓ 校园网钥匙串服务签名有效'
fi
print '✓ 应用签名有效'
facts=$("$bin" --status)
function cat_box_field() {
    /usr/bin/plutil -extract "$1" raw -o - - <<< "$facts"
}
print "  版本 $(cat_box_field version)"
if [[ "$(cat_box_field runningInstances)" != 1 ]]; then
    print -u2 '工具箱未运行，或存在多个实例。'; exit 1
fi
if /bin/launchctl print "$service" >/dev/null 2>&1 || [[ -e "$HOME/Library/LaunchAgents/local.uu-unic.switch.plist" ]]; then
    print -u2 '仍存在独立版 UU-Unic 登录项。'; exit 1
fi
pid=$(/usr/sbin/lsof -t "$data/CatToolbox/instance.lock" 2>/dev/null || true)
controller=$(/usr/sbin/lsof -t "$data/UU-Unic/switch.lock" 2>/dev/null || true)
if [[ -z "$pid" || "$pid" != "$controller" || "$(/bin/ps -p "$pid" -o comm=)" != "$bin" ]]; then
    print -u2 '无法确认应用与剪贴板控制程序属于同一进程。'; exit 1
fi
print "✓ 工具箱与剪贴板切换共用一个进程（PID $pid）"
if [[ "$(cat_box_field hasPauseReceipt)" == true ]]; then
    print '  已记录工具箱管理的暂停'
else
    print '  没有待恢复的暂停'
fi
if [[ "$(cat_box_field login)" == enabled ]]; then
    print '✓ macOS 登录项已启用'
else
    print -u2 "登录项当前状态为 $(cat_box_field login)。"; exit 1
fi
