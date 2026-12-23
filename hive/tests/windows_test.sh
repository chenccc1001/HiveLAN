#!/bin/bash
set -u
cd "$(dirname "$0")" || exit 1
if command -v pwsh >/dev/null; then
    tmp=$(mktemp -d) || exit 1
    trap 'rm -rf "$tmp"' EXIT
    HOME="$tmp" pwsh -NoProfile -File windows.ps1 "$tmp" || exit 1
else
    echo '未安装 pwsh，跳过 PowerShell 函数测试。'
fi
