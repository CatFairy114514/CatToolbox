# Sourced by release and by isolated signing tests. The vault owner must keep
# its exact code directory across updates, not just its certificate.
catVaultRel="Contents/XPCServices/CampusVault.xpc"
catVaultID=local.fairycat.CatToolbox.CampusVault
catVaultDir="$HOME/Library/Application Support/CatToolbox/Signing"
catVaultInputs=(Sources/CatToolbox/Campus/CampusVaultWire.swift Sources/CatToolbox/Campus/CampusKeychain.swift Developer/CampusVault/Service.swift)

function verify_cat_vault() {
    local service="$1" expected="$2"
    [[ ! -L "$service" && -d "$service" && "$catSigningIdentity" != - &&
        "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$service/Contents/Info.plist")" == "$expected" ]] || return 1
    /usr/bin/codesign --verify --strict -R="identifier \"$expected\" and certificate leaf = H\"$catSigningIdentity\"" "$service"
}
function compile_cat_vault() {
    local service="$1" identifier="$2"
    shift 2
    /bin/mkdir -p "$service/Contents/MacOS"
    /bin/cp Developer/CampusVault/Info.plist "$service/Contents/Info.plist"
    /usr/bin/plutil -replace CFBundleIdentifier -string "$identifier" "$service/Contents/Info.plist"
    /usr/bin/swiftc -swift-version 6 -O -D VAULT_SERVICE "$@" "${catVaultInputs[@]}" -o "$service/Contents/MacOS/CampusVault"
    /usr/bin/codesign --force --options runtime --sign "$catSigningIdentity" --timestamp=none "$service"
    verify_cat_vault "$service" "$identifier"
}
function install_cat_vault_resource() {
    local destination="$1/$catVaultRel" installed="/Applications/Cat的工具箱.app/$catVaultRel"
    local cache="$catVaultDir/CampusVault.xpc" sourceHash previousHash
    sourceHash="$(/usr/bin/shasum -a 256 "${catVaultInputs[@]}" Developer/CampusVault/Info.plist | /usr/bin/shasum -a 256 | /usr/bin/cut -d ' ' -f 1)"
    /bin/mkdir -p "${destination:h}"
    if [[ -f "$catVaultDir/vault.sha256" ]]; then
        previousHash="$(<"$catVaultDir/vault.sha256")"
        if [[ "$sourceHash" != "$previousHash" ]]; then
            print -u2 '钥匙串服务源码有变动。请先核对升级与迁移，避免覆盖已授权的服务。'
            return 1
        fi
    fi
    if [[ -e "$installed" ]]; then
        verify_cat_vault "$installed" "$catVaultID" || return 1
        /usr/bin/ditto "$installed" "$destination"
    elif [[ -e "$cache" ]]; then
        verify_cat_vault "$cache" "$catVaultID" || return 1
        /usr/bin/ditto "$cache" "$destination"
    else
        compile_cat_vault "$destination" "$catVaultID"
        /usr/bin/ditto "$destination" "$cache"
    fi
    verify_cat_vault "$destination" "$catVaultID" || return 1
    if [[ ! -e "$catVaultDir/vault.sha256" ]]; then
        (setopt noclobber; print -r -- "$sourceHash" > "$catVaultDir/vault.sha256")
    fi
}
function verify_cat_vault_update() {
    local candidate="$1/$catVaultRel" installed="/Applications/Cat的工具箱.app/$catVaultRel"
    if [[ "$catSigningIdentity" == - && ! -e "$installed" ]]; then return 0; fi
    verify_cat_vault "$candidate" "$catVaultID" || return 1
    if [[ -e "$installed" ]]; then
        verify_cat_vault "$installed" "$catVaultID" || return 1
        /usr/bin/cmp -s "$installed/Contents/MacOS/CampusVault" "$candidate/Contents/MacOS/CampusVault" || {
            print -u2 '后台钥匙串组件与已授权版本不同，已保留现有应用。'
            return 1
        }
    fi
}
