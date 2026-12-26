#!/bin/zsh
# Test only the installer's read-only predicate with disposable data.
# Never source install.sh, run a real update or contact the installed toolbox.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p .build
export CAT_FAKE_IDLE=true
base=$(/usr/bin/mktemp -d "$PWD/.build/scene-guard.XXXXXX")
trap '/bin/rm -rf "$base"' EXIT
support="$base/Support"
stage="$base/Stage"
mkdir -p "$stage/new.app/Contents/MacOS" "$support/CatToolbox/Tools/clipboard" "$support/CatToolbox/Tools/scenes" "$support/UU-Unic"
cat > "$stage/new.app/Contents/MacOS/CatToolbox" <<'PROBE'
#!/bin/zsh
print "{\"updateIdle\": ${CAT_FAKE_IDLE:-true}}"
PROBE
chmod 700 "$stage/new.app/Contents/MacOS/CatToolbox"
# Use just the existing predicate, substituting a fixed assertion string.
sed -n '/^function cat_require_update_idle()/,/^}/p' Scripts/install.sh |
    sed 's|power=\$(/usr/bin/pmset -g assertions)|power="$test_assertions"|' > "$base/guard.zsh"
grep -q 'power="$test_assertions"' "$base/guard.zsh"
source "$base/guard.zsh"
function test_update_guard() {
    local expected="$1" label="$2" rc=0
    cat_require_update_idle >/dev/null 2>&1 || rc=$?
    [[ "$rc" == "$expected" ]] || { print "FAILED $label $rc"; exit 1; }
    print "$label $rc OK"
}
test_assertions="BackgroundTask"
test_update_guard 0 idle
for flag in CatToolbox.ScreenOff CatToolbox.DisplayAwake CatToolbox.Scenes.MC; do
    test_assertions="PreventUserIdleSystemSleep $flag"
    test_update_guard 75 "$flag"
done
test_assertions="external hold"
for name in CatToolbox/Tools/clipboard/manual-pause.json UU-Unic/paused-revision CatToolbox/Tools/scenes/recovery.json; do
    print '{}' > "$support/$name"
    test_update_guard 75 "$name"
    rm "$support/$name"
done
export CAT_FAKE_IDLE=false
test_update_guard 75 remote
export CAT_FAKE_IDLE=true
test_update_guard 0 ready
