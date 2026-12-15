#!/bin/bash
# HiveLAN 一行安装（macOS）。现在从源码编译（没有 Go 会自动下载）；发布后改为直接下载编译好的程序。
#   git clone <仓库地址> && cd HiveLAN && bash scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/../hivelan"
GO=$(command -v go || true)
[ -z "$GO" ] && [ -x "$HOME/.local/go/bin/go" ] && GO="$HOME/.local/go/bin/go"
if [ -z "$GO" ] || ! "$GO" version | grep -qE 'go1\.(2[7-9]|[3-9][0-9])'; then
  # 没有合适的 Go：自动下载官方 Go 放进 ~/.hivelan/go（只给编译用，不改你的系统）
  GOVER=1.27.5
  ARCH=$(uname -m); [ "$ARCH" = "x86_64" ] && ARCH=amd64
  echo "正在下载编译工具（Go $GOVER，约 70MB，只需一次）…"
  mkdir -p "$HOME/.hivelan"
  curl -fL --progress-bar "https://go.dev/dl/go$GOVER.darwin-$ARCH.tar.gz" -o "$HOME/.hivelan/go.tgz" || {
    echo "下载失败。如果你在用代理软件，打开它的「系统代理」再试一次。"; exit 1; }
  rm -rf "$HOME/.hivelan/go" && tar -xzf "$HOME/.hivelan/go.tgz" -C "$HOME/.hivelan" && rm -f "$HOME/.hivelan/go.tgz"
  GO="$HOME/.hivelan/go/bin/go"
fi
mkdir -p "$HOME/.local/bin"
echo "正在编译（第一次要下载依赖，可能要几分钟）…"
"$GO" build -trimpath -ldflags "-s -w" -o "$HOME/.local/bin/hivelan" .
echo "已安装到 ~/.local/bin/hivelan"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "提示：把 ~/.local/bin 加进 PATH，或者直接用 ~/.local/bin/hivelan";; esac
"$HOME/.local/bin/hivelan" up
