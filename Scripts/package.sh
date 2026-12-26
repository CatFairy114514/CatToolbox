#!/bin/zsh
# Build self-contained local archives without copying runtime data or build caches.
set -euo pipefail
cd "${0:A:h}/.."
case "${1:-}" in
  '') ./Scripts/build.sh release ;;
  --skip-build) ;;
  *) print -u2 'Usage: Scripts/package.sh [--skip-build]'; exit 2 ;;
esac
app="$PWD/Artifacts/Cat的工具箱.app"
/usr/bin/codesign --verify --strict "$app"
source Scripts/release-signing.sh
verify_cat_release_identity "$app"
source Scripts/campus-vault.sh
source Scripts/network-order.sh
verify_cat_vault_update "$app"
verify_cat_network_service "$app"
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
label="CatToolbox-$version"
arch=$(/usr/bin/arch)
temp=$(/usr/bin/mktemp -d "$PWD/.build/archive.XXXXXXXX")
trap '/bin/rm -rf "$temp"' EXIT
sourceDir="$temp/CatToolbox"
/bin/mkdir -p "$sourceDir/Artifacts" "$temp/verify"
/bin/cp -R .gitignore .swift-format README.md Package.swift Developer Docs Resources Scripts Sources Tests "$sourceDir/"
/bin/cp -R Artifacts/Icon.png Artifacts/Preview "$sourceDir/Artifacts/"
/usr/bin/find "$sourceDir" -name .DS_Store -delete
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$temp/$label-$arch.zip"
# The macOS application needs its native metadata. The portable source archive
# needs UTF-8 flags on Chinese filenames, which ditto omits on this system.
/usr/bin/python3 -I -B -m zipfile -c "$temp/$label-source.zip" "$sourceDir"
/usr/bin/ditto -x -k "$temp/$label-$arch.zip" "$temp/verify"
/usr/bin/codesign --verify --strict "$temp/verify/Cat的工具箱.app"
/usr/bin/cmp "$app/Contents/MacOS/CatToolbox" "$temp/verify/Cat的工具箱.app/Contents/MacOS/CatToolbox"
/usr/bin/unzip -tq "$temp/$label-source.zip"
/bin/mv "$temp/$label-$arch.zip" "$temp/$label-source.zip" Artifacts/
cd Artifacts
/usr/bin/shasum -a 256 "$label-$arch.zip" "$label-source.zip" > SHA256SUMS
/usr/bin/shasum -a 256 -c SHA256SUMS
