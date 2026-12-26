# A signed, opt-in launchd helper. Packaging never registers or starts the service.
catNetworkID=local.fairycat.CatToolbox.NetworkOrder
catNetworkBin="Contents/MacOS/CatNetworkOrder"
catNetworkPlist="Contents/Library/LaunchDaemons/$catNetworkID.plist"
function verify_cat_network_service() {
    local app="$1" owner
    if [[ "$catSigningIdentity" == - ]]; then
        [[ ! -e "$app/$catNetworkBin" && ! -e "$app/$catNetworkPlist" ]]
        return
    fi
    owner="$(/usr/bin/plutil -extract CatNetworkOrderOwner raw -o - "$app/Contents/Info.plist")"
    [[ "$owner" == "$UID" && "$UID" != 0 && ! -L "$app/$catNetworkBin" &&
        -x "$app/$catNetworkBin" && ! -L "$app/$catNetworkPlist" && -f "$app/$catNetworkPlist" ]] || return 1
    /usr/bin/cmp -s "Developer/NetworkOrder/$catNetworkID.plist" "$app/$catNetworkPlist" || return 1
    /usr/bin/codesign --verify --strict -R="identifier \"$catNetworkID\" and certificate leaf = H\"$catSigningIdentity\" and !(entitlement[\"com.apple.security.get-task-allow\"] exists)" "$app/$catNetworkBin"
}

function install_cat_network_resource() {
    local app="$1" temp="$2"
    [[ "$UID" != 0 && "$catSigningIdentity" != - ]] || return 1
    /bin/mkdir -p "$app/Contents/Library/LaunchDaemons"
    /bin/cp "Developer/NetworkOrder/$catNetworkID.plist" "$app/$catNetworkPlist"
    /usr/bin/plutil -lint "$app/$catNetworkPlist"
    /usr/bin/plutil -insert CatNetworkOrderOwner -integer "$UID" "$app/Contents/Info.plist"
    print -r -- "enum LineServiceOwner { static let uid: UInt32 = $UID }" > "$temp/LineServiceOwner.swift"
    /usr/bin/swiftc -swift-version 6 -O \
        Sources/CatToolbox/Diagnostics/{NetworkRoute,NetworkLines,LineWriter,LineServiceWire}.swift \
        Developer/NetworkOrder/Service.swift "$temp/LineServiceOwner.swift" -o "$app/$catNetworkBin"
    /usr/bin/codesign --force --options runtime --identifier "$catNetworkID" \
        --sign "$catSigningIdentity" --timestamp=none "$app/$catNetworkBin"
    verify_cat_network_service "$app"
}
