#!/bin/zsh
# Finder shortcut to the same guarded, signed update as the command-line path.
set -eu
cd "${0:A:h}/.."
if [[ ! -x "Artifacts/Cat的工具箱.app/Contents/MacOS/CatToolbox" ]]; then
    print -u2 '没有找到已构建的工具箱。请在原项目中打开本文件。'
    exit 1
fi
print '正在核验新版。远控、同步暂停或服务器情景尚未结束时，将保留当前工具箱。'
exec ./Scripts/install.sh --skip-build
