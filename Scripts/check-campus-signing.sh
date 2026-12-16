#!/bin/zsh
# Opt-in, signed test apps, synthetic items in a unique service. No real accounts.
set -euo pipefail
umask 077
cd "${0:A:h}/.."
source Scripts/release-signing.sh
source Scripts/campus-vault.sh
[[ "$catSigningIdentity" != - ]] || { print -u2 '需要本机签名身份。'; exit 1; }
mkdir -p .build
tmp=$(/usr/bin/mktemp -d "$PWD/.build/vault-test.XXXXXXXX")
trap '/bin/rm -rf "$tmp"' EXIT
testHost="local.fairycat.CatToolbox.VaultTestHost.$(/usr/bin/uuidgen)"
/usr/bin/sed "s/local.fairycat.CatToolbox.VaultTestHost/$testHost/g" "$catVaultInputs[1]" > "$tmp/Wire.swift"
catVaultInputs[1]="$tmp/Wire.swift"
compile_cat_vault "$tmp/CampusVault.xpc" "$testHost.CampusVault" -D VAULT_CHECK
for build in A B; do
    app="$tmp/$build.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/XPCServices"
    /usr/bin/ditto "$tmp/CampusVault.xpc" "$app/$catVaultRel"
    cp Resources/Info.plist "$app/Contents/Info.plist"
    /usr/bin/plutil -replace CFBundleIdentifier -string "$testHost" "$app/Contents/Info.plist"
    flags=(-D VAULT_CHECK)
    if [[ "$build" == B ]]; then flags+=(-D NEXT_BUILD); fi
    /usr/bin/swiftc -swift-version 6 "${flags[@]}" "$tmp/Wire.swift" Sources/CatToolbox/Campus/CampusVault.swift Developer/CampusVault/Check.swift -o "$app/Contents/MacOS/CatToolbox"
    /usr/bin/codesign --force --options runtime --sign "$catSigningIdentity" --timestamp=none "$app"
    /usr/bin/codesign --verify --strict --deep "$app"
done
bin="Contents/MacOS/CatToolbox"
if /usr/bin/cmp -s "$tmp/A.app/$bin" "$tmp/B.app/$bin"; then exit 1; fi
verify_cat_release_continuity "$tmp/A.app" "$tmp/B.app"
/usr/bin/ditto "$tmp/B.app" "$tmp/Other.app"
/usr/bin/codesign --force --sign "$catSigningIdentity" -i "$testHost.Other" --timestamp=none "$tmp/Other.app"
if verify_cat_release_continuity "$tmp/A.app" "$tmp/Other.app" 2>/dev/null; then exit 1; fi
function cleanup_cat_vault_check() {
    local rc=$?
    trap - EXIT
    if ! "$tmp/A.app/$bin" remove; then print -u2 "未能清理虚拟记录 $testHost"; rc=1; fi
    /bin/rm -rf "$tmp"
    exit "$rc"
}
trap cleanup_cat_vault_check EXIT
"$tmp/A.app/$bin" create
"$tmp/B.app/$bin" update
"$tmp/Other.app/$bin" deny
"$tmp/A.app/$bin" verify
"$tmp/B.app/$bin" verify
