#!/bin/zsh
# A short-lived companion for 1.8.0 only. No installation or login registration.
set -euo pipefail
cd "${0:A:h}/.."
umask 077
source Scripts/release-signing.sh
target=/Applications/Cat的工具箱.app
app="$PWD/.build/UU临时镜像.app"
identifier=local.fairycat.CatToolbox.DisplaySession
function current_toolbox_pid() {
    /bin/ps -ax -o uid=,pid=,comm= | /usr/bin/awk -v app="$target/Contents/MacOS/CatToolbox" \
        -v uid="$UID" '$1 == uid && $3 == app {print $2}'
}
function current_companion_pid() {
    /bin/ps -ax -o uid=,pid=,comm= | /usr/bin/awk -v app="$app/Contents/MacOS/CatDisplaySession" \
        -v uid="$UID" '$1 == uid && $3 == app {print $2}'
}
if [[ -n "$(current_companion_pid)" ]]; then print '临时版正在运行。'; exit 0; fi
verify_cat_release_identity "$target"
pid=$(current_toolbox_pid)
[[ "$pid" == <-> && "$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$target/Contents/Info.plist")" == 1.8.0 ]] || {
    print -u2 '临时版只跟随正在运行的 1.8.0。'; exit 75
}
/usr/bin/swift build -j 4 -c release --product CatDisplaySession
bin=$(/usr/bin/swift build -c release --show-bin-path)
"$bin/CatDisplaySession" --check-lifetime
stage=$(/usr/bin/mktemp -d "$PWD/.build/uu-session.XXXXXX")
trap '/bin/rm -rf "$stage"' EXIT
bundle="$stage/UU临时镜像.app"
mkdir -p "$bundle/Contents/MacOS"
cp "$bin/CatDisplaySession" "$bundle/Contents/MacOS/"
info="$bundle/Contents/Info.plist"
/usr/bin/plutil -create xml1 "$info"
/usr/bin/plutil -insert CFBundleIdentifier -string "$identifier" "$info"
/usr/bin/plutil -insert CFBundleName -string UU临时镜像 "$info"
/usr/bin/plutil -insert CFBundleExecutable -string CatDisplaySession "$info"
/usr/bin/plutil -insert CFBundlePackageType -string APPL "$info"
/usr/bin/plutil -insert CFBundleVersion -string 1 "$info"
/usr/bin/plutil -insert LSUIElement -bool true "$info"
/usr/bin/plutil -insert NSSupportsAutomaticTermination -bool false "$info"
/usr/bin/codesign --force --options runtime --sign "$catSigningIdentity" --timestamp=none "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
[[ "$(current_toolbox_pid)" == "$pid" && -z "$(current_companion_pid)" ]] || exit 75
if [[ -e "$app" ]]; then
    [[ ! -L "$app" && "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == "$identifier" ]] || exit 1
    mv "$app" "$stage/old.app"
fi
mv "$bundle" "$app"
/usr/bin/open -g "$app" --args --follow "$pid"
for attempt in {1..30}; do
    [[ -n "$(current_companion_pid)" ]] && break
    /bin/sleep 0.1
done
/bin/sleep 1
[[ "$(current_toolbox_pid)" == "$pid" && "$(current_companion_pid)" == <-> ]] || {
    print -u2 '未确认临时版启动。'; exit 1
}
print "UU 临时镜像正在运行，随当前工具箱退出。"
"$app/Contents/MacOS/CatDisplaySession" --check
