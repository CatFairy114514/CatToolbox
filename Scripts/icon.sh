#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p .build/assets
xcrun swiftc Developer/Icon.swift Sources/CatToolbox/Visuals/CatMark.swift -o .build/assets/paint
.build/assets/paint .build/assets/CatToolbox.iconset
/usr/bin/iconutil -c icns .build/assets/CatToolbox.iconset -o Resources/CatToolbox.icns
