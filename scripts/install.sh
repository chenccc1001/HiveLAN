#!/bin/bash
# HiveLAN 安装（macOS）。一般不用手动运行：把仓库地址丢给你的 Codex / Claude Code，它会照 SKILL.md 来装。
#   指挥电脑：bash scripts/install.sh
#   帮手电脑：bash scripts/install.sh --pair ABCD-EFGH   （配对码从指挥电脑的网页上复制）
set -euo pipefail
PAIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --pair) PAIR="${2:-}"; shift 2 ;;
    *) echo "不认识的参数：${1}"; exit 2 ;;
  esac
done
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/hivelan"

GO=$(command -v go || true)
[ -z "$GO" ] && [ -x "$HOME/.local/go/bin/go" ] && GO="$HOME/.local/go/bin/go"
[ -z "$GO" ] && [ -x "$HOME/.hivelan/go/bin/go" ] && GO="$HOME/.hivelan/go/bin/go"
if [ -z "$GO" ] || ! "$GO" version | grep -qE 'go1\.(2[7-9]|[3-9][0-9])'; then
  # 没有合适的 Go：自动下载官方 Go 放进 ~/.hivelan/go（只给编译用，不改你的系统）
  GOVER=1.27.5
  ARCH=$(uname -m); [ "$ARCH" = "x86_64" ] && ARCH=amd64
  echo "正在下载编译工具（Go ${GOVER}，约 70MB，只需一次）…"
  mkdir -p "$HOME/.hivelan"
  curl -fL --progress-bar "https://go.dev/dl/go$GOVER.darwin-$ARCH.tar.gz" -o "$HOME/.hivelan/go.tgz" || {
    echo "下载失败。如果你在用代理软件，打开它的「系统代理」再试一次。"; exit 1; }
  rm -rf "$HOME/.hivelan/go" && tar -xzf "$HOME/.hivelan/go.tgz" -C "$HOME/.hivelan" && rm -f "$HOME/.hivelan/go.tgz"
  GO="$HOME/.hivelan/go/bin/go"
fi

mkdir -p "$HOME/.local/bin"
echo "正在编译（第一次要下载依赖，可能要几分钟）…"
"$GO" build -trimpath -ldflags "-s -w" -o "$HOME/.local/bin/hivelan.new" .
HV="$HOME/.local/bin/hivelan"
"$HV" down >/dev/null 2>&1 || true   # 重装时先停掉旧的
mv "$HOME/.local/bin/hivelan.new" "$HV"
echo "已安装到 ~/.local/bin/hivelan"

REPO=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)
ARGS=()
[ -n "$REPO" ] && ARGS+=(--repo "$REPO")
[ -n "$PAIR" ] && ARGS+=(--pair "$PAIR")
"$HV" init ${ARGS[@]+"${ARGS[@]}"}

# 让这台电脑上的 Claude Code / Codex 以后自己会派活：放一份说明书（skill）
for d in "$HOME/.claude" "$HOME/.codex"; do
  if [ -d "$d" ]; then
    mkdir -p "$d/skills/hivelan" && cp "$ROOT/SKILL.md" "$d/skills/hivelan/SKILL.md"
    echo "已教会 $(basename "$d" | tr -d .) 派活"
  fi
done

"$HV" up
