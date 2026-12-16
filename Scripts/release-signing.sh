# Sourced by the release build and installer. Never downgrade a pinned
# release to an ad-hoc signature, even when installing with --skip-build.
catSigningPin="$HOME/Library/Application Support/CatToolbox/Signing/release.sha1"
catSigningIdentity=-
if [[ -e "$catSigningPin" || -L "$catSigningPin" ]]; then
    if [[ -L "$catSigningPin" || ! -f "$catSigningPin" || ! -O "$catSigningPin" ]]; then
        print -u2 '无法确认发布签名配置，已停止。'; exit 1
    fi
    catSigningIdentity="$(<"$catSigningPin")"
    if [[ ! "$catSigningIdentity" =~ '^[0-9A-F]{40}$' ]]; then
        print -u2 '本机发布签名指纹无效，已停止。'; exit 1
    fi
fi

function verify_cat_release_identity() {
    if [[ "$catSigningIdentity" != - ]]; then
        /usr/bin/codesign --verify --strict -R="identifier \"local.fairycat.CatToolbox\" and certificate leaf = H\"$catSigningIdentity\"" "$1"
    fi
}

# Protect an existing signed installation even if the public pin was lost.
# A hash-only ad hoc installation has no stable requirement to carry over.
function verify_cat_release_continuity() {
    local installed="$1" candidate="$2" requirement metadata
    metadata="$(/usr/bin/codesign -dv "$installed" 2>&1)" || return 1
    if /usr/bin/grep -qx 'Signature=adhoc' <<< "$metadata"; then return 0; fi
    requirement="$(/usr/bin/codesign -d -r- "$installed" 2>&1 | /usr/bin/sed -n 's/^designated => //p')" || return 1
    if [[ -z "$requirement" ]] || ! /usr/bin/codesign --verify --strict -R="$requirement" "$candidate"; then
        print -u2 '更新包未沿用当前应用的签名身份。为保留钥匙串授权，已停止更新。'
        return 1
    fi
}
