#!/bin/bash
# HiveLAN 一行安装（macOS）。现在从源码编译（需要 Go）；发布后改为直接下载编译好的程序。
#   git clone <仓库地址> && cd HiveLAN && bash scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/../hivelan"
GO=$(command -v go || true)
[ -z "$GO" ] && [ -x "$HOME/.local/go/bin/go" ] && GO="$HOME/.local/go/bin/go"
if [ -z "$GO" ]; then
  echo "需要 Go 才能从源码安装：https://go.dev/dl/ （发布正式版后就不需要了）"; exit 1
fi
mkdir -p "$HOME/.local/bin"
echo "正在编译（第一次要下载依赖，可能要几分钟）…"
"$GO" build -trimpath -ldflags "-s -w" -o "$HOME/.local/bin/hivelan" .
echo "已安装到 ~/.local/bin/hivelan"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "提示：把 ~/.local/bin 加进 PATH，或者直接用 ~/.local/bin/hivelan";; esac
"$HOME/.local/bin/hivelan" up
echo
echo "装好后，想让 Claude Code / Codex 学会派活，运行：hivelan setup-agents"
