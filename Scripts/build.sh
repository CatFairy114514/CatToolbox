#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
cfg="${1:-release}"
if [[ "$cfg" != release && "$cfg" != debug ]]; then print 'Use release or debug'; exit 2; fi
mkdir -p .build Artifacts
if [[ ! -f Resources/CatToolbox.icns || Developer/Icon.swift -nt Resources/CatToolbox.icns || Sources/CatToolbox/Visuals/CatMark.swift -nt Resources/CatToolbox.icns ]]; then
    ./Scripts/icon.sh
fi
if ! /usr/bin/swift build -j 6 -c "$cfg" --product CatToolbox > ".build/${cfg}.log" 2>&1; then
    grep -E '\.swift:[0-9]+:[0-9]+: (warning|error)|^error:' ".build/${cfg}.log" | cut -c1-360 | head -60
    exit 1
fi
bin=$(/usr/bin/swift build -c "$cfg" --show-bin-path)
label=Cat的工具箱
if [[ "$cfg" == debug ]]; then label=Cat工具箱预览; fi
app="$PWD/Artifacts/$label.app"
tmp=$(/usr/bin/mktemp -d "$PWD/.build/bundle.XXXXXX")
trap '/bin/rm -rf "$tmp"' EXIT
stage="$tmp/$label.app"
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
cp "$bin/CatToolbox" "$stage/Contents/MacOS/CatToolbox"
cp Resources/Info.plist "$stage/Contents/Info.plist"
cp Resources/CatToolbox.icns "$stage/Contents/Resources/"
/usr/bin/plutil -lint Resources/PrivacyInfo.xcprivacy
cp Resources/PrivacyInfo.xcprivacy "$stage/Contents/Resources/"
if [[ "$cfg" == debug ]]; then
    /usr/bin/plutil -replace CFBundleIdentifier -string local.fairycat.CatToolbox.preview "$stage/Contents/Info.plist"
    /usr/bin/plutil -replace CFBundleDisplayName -string "$label" "$stage/Contents/Info.plist"
    /usr/bin/plutil -replace CFBundleName -string "$label" "$stage/Contents/Info.plist"
    if [[ "${CAT_PREVIEW_SETTINGS:-0}" == 1 ]]; then
        /usr/bin/plutil -replace CatPreviewSettingsFirst -bool true "$stage/Contents/Info.plist"
    fi
fi
/usr/bin/plutil -lint "$stage/Contents/Info.plist"
if [[ "$cfg" == release ]]; then
    source Scripts/release-signing.sh
    source Scripts/campus-vault.sh
    source Scripts/network-order.sh
    if [[ "$catSigningIdentity" != - ]]; then
        install_cat_vault_resource "$stage"
        install_cat_network_resource "$stage" "$tmp"
    else
        print -u2 '当前未设置本机签名，校园账号功能不可用。请先运行 /usr/bin/python3 -I -B Scripts/setup-local-signing.py。'
    fi
    /usr/bin/codesign --force --options runtime --sign "$catSigningIdentity" --timestamp=none "$stage"
    verify_cat_release_identity "$stage"
    verify_cat_vault_update "$stage"
    verify_cat_network_service "$stage"
else
    /usr/bin/codesign --force --sign - --timestamp=none "$stage"
fi
/usr/bin/codesign --verify --strict "$stage"
if [[ -d "$app" ]]; then
    if [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" != "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$stage/Contents/Info.plist")" ]]; then print "Unexpected bundle. Aborted."; exit 2; fi
    mv "$app" "$tmp/previous.app"
fi
mv "$stage" "$app"
print "$app"
