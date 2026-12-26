#!/bin/zsh
# Validate the bundled identities without enrolling, launching or authorizing a daemon.
set -euo pipefail
cd "${0:A:h}/.."
source Scripts/release-signing.sh
source Scripts/network-order.sh
app="$PWD/Artifacts/Cat的工具箱.app"
[[ "$catSigningIdentity" != - && -d "$app" ]] || { print -u2 '需要先构建签名正式版。'; exit 1; }
verify_cat_release_identity "$app"
verify_cat_network_service "$app"
host="$app/Contents/MacOS/CatToolbox"
helper="$app/$catNetworkBin"
"$host" --check-network-service
if /usr/bin/codesign --verify --strict -R="identifier \"$catNetworkID\" and certificate leaf = H\"$catSigningIdentity\"" "$host" 2>/dev/null; then
    print -u2 '选路服务身份校验错误。'
    exit 1
fi
if verify_cat_release_identity "$helper" 2>/dev/null; then
    print -u2 '主程序身份校验错误。'
    exit 1
fi
# Use a disposable copy, preserving the real bundle and all system settings.
temp=$(/usr/bin/mktemp -d "$PWD/.build/network-check.XXXXXXXX")
trap '/bin/rm -rf "$temp"' EXIT
copy="$temp/Check.app"
/usr/bin/ditto "$app" "$copy"
/bin/mv "$copy/$catNetworkBin" "$temp/removed"
if "$copy/Contents/MacOS/CatToolbox" --check-network-service; then exit 1; fi
/bin/cp "$host" "$copy/$catNetworkBin"
if "$copy/Contents/MacOS/CatToolbox" --check-network-service; then exit 1; fi
/bin/mv -f "$temp/removed" "$copy/$catNetworkBin"
/usr/bin/plutil -replace Label -string invalid "$copy/$catNetworkPlist"
if "$copy/Contents/MacOS/CatToolbox" --check-network-service; then exit 1; fi
print "✓ 选路服务签名有效，拒绝缺失、身份互换和更改过的服务配置"
