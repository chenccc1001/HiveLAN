#!/bin/bash
# HiveLAN 安装（macOS）。一般不用手动运行：把仓库地址丢给你的 Codex / Claude Code，它会照 SKILL.md 来装。
#   指挥电脑：bash scripts/install.sh
#   帮手电脑：bash scripts/install.sh --invite HL1.xxxx   （邀请码从指挥电脑的网页上复制）
#
# 重装、升级都用它。任何一步失败，都会把原来的程序和设置恢复原样、重新启动，不会把能用的弄坏。
set -euo pipefail

INVITE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --invite|--pair)
      if [ $# -lt 2 ] || [ -z "${2}" ] || [ "${2#--}" != "${2}" ]; then
        echo "出错了：${1} 后面要跟邀请码（从指挥电脑的网页上复制）"; exit 2
      fi
      INVITE="${2}"; shift 2 ;;
    *) echo "出错了：不认识的参数 ${1}"; exit 2 ;;
  esac
done
[ "$(uname -s)" = "Darwin" ] || { echo "出错了：HiveLAN 目前只支持 macOS"; exit 2; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$HOME/.local/bin"
HV="$BIN/hivelan"
STATE="${HIVELAN_HOME:-$HOME/.hivelan}"
GOVER=1.27.5
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ---------- 1. 找一个够新的 Go（编译用） ----------
go_ok() { [ -x "${1}" ] && "${1}" version 2>/dev/null | grep -qE 'go1\.(2[7-9]|[3-9][0-9])(\.|[^0-9]|$)'; }
GO=""
for cand in "$(command -v go || true)" "$HOME/.local/go/bin/go" "$STATE/go/bin/go"; do
  if [ -n "$cand" ] && go_ok "$cand"; then GO="$cand"; break; fi
done
if [ -z "$GO" ]; then
  # 没有合适的 Go：下载官方 Go 放进 ~/.hivelan/go（只给编译用，不改你的系统），并核对官方校验值
  ARCH=$(uname -m); [ "$ARCH" = "x86_64" ] && ARCH=amd64
  PKG="go${GOVER}.darwin-${ARCH}.tar.gz"
  echo "正在下载编译工具（Go ${GOVER}，约 70MB，只需一次）…"
  curl -fsSL "https://dl.google.com/go/${PKG}.sha256" -o "$TMP/go.sha256" &&
    curl -fL --progress-bar "https://dl.google.com/go/${PKG}" -o "$TMP/go.tgz" || {
      echo "出错了：下载失败。如果你在用代理软件，打开它的「系统代理」再试一次。"; exit 1; }
  WANT=$(tr -d ' \n' < "$TMP/go.sha256")
  GOT=$(shasum -a 256 "$TMP/go.tgz" | cut -d' ' -f1)
  [ -n "$WANT" ] && [ "$WANT" = "$GOT" ] || { echo "出错了：下载的文件校验不对（可能被网络篡改），没有安装。"; exit 1; }
  mkdir -p "$TMP/goroot" && tar -xzf "$TMP/go.tgz" -C "$TMP/goroot"
  mkdir -p "$STATE"
  rm -rf "$STATE/go.old"
  [ -d "$STATE/go" ] && mv "$STATE/go" "$STATE/go.old"
  mv "$TMP/goroot/go" "$STATE/go" && rm -rf "$STATE/go.old"
  GO="$STATE/go/bin/go"
  go_ok "$GO" || { echo "出错了：编译工具装好了但运行不了"; exit 1; }
fi

# ---------- 2. 编译到临时位置，先检查参数（这时还没动原来的） ----------
echo "正在编译（第一次要下载依赖，可能要几分钟）…"
(cd "$ROOT/hivelan" && "$GO" build -trimpath -ldflags "-s -w" -o "$TMP/hivelan" .)
REPO=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)
ARGS=()
[ -n "$REPO" ] && ARGS+=(--repo "$REPO")
[ -n "$INVITE" ] && ARGS+=(--invite "$INVITE")
"$TMP/hivelan" init --check ${ARGS[@]+"${ARGS[@]}"}   # 邀请过期、这台已经是别人的帮手等，在这里就报出来
NEWVER=$("$TMP/hivelan" version)

# ---------- 3. 备份 → 停 → 换 → 启动；失败就恢复 ----------
mkdir -p "$BIN" "$STATE"
HAD_OLD=0
if [ -x "$HV" ]; then HAD_OLD=1; cp -p "$HV" "$TMP/hivelan.old"; fi
[ -f "$STATE/config.json" ] && cp -p "$STATE/config.json" "$TMP/config.old"

PORT=$(sed -n 's/.*"web_port": *\([0-9][0-9]*\).*/\1/p' "$STATE/config.json" 2>/dev/null | head -1)
PORT=${PORT:-7788}
port_busy() { nc -z 127.0.0.1 "$PORT" >/dev/null 2>&1; }

restore() {
  echo "安装没完成，正在恢复原来的 HiveLAN…"
  [ "$HAD_OLD" = 1 ] && cp -p "$TMP/hivelan.old" "$HV"
  [ -f "$TMP/config.old" ] && cp -p "$TMP/config.old" "$STATE/config.json"
  [ "$HAD_OLD" = 1 ] && "$HV" up >/dev/null 2>&1 && echo "已恢复原来的版本，照常运行。"
}

if [ "$HAD_OLD" = 1 ]; then
  "$HV" down >/dev/null 2>&1 || true
fi
for _ in $(seq 1 30); do port_busy || break; sleep 0.5; done
if port_busy; then
  echo "出错了：端口 ${PORT} 还被占着（旧的 HiveLAN 没停下来，或别的程序在用）。没有做任何改动。"
  [ "$HAD_OLD" = 1 ] && "$HV" up >/dev/null 2>&1 || true
  exit 1
fi

trap 'restore; rm -rf "$TMP"' ERR
cp "$TMP/hivelan" "$BIN/.hivelan.new" && mv "$BIN/.hivelan.new" "$HV"
echo "已安装到 ~/.local/bin/hivelan（${NEWVER}）"
"$HV" init ${ARGS[@]+"${ARGS[@]}"}

# ---------- 4. 让这台电脑上的 AI 以后自己会派活：放一份说明书（skill） ----------
for d in "$HOME/.claude/skills" "$HOME/.codex/skills" "$HOME/.agents/skills"; do
  if [ -d "$(dirname "$d")" ]; then
    mkdir -p "$d/hivelan" && cp "$ROOT/SKILL.md" "$d/hivelan/SKILL.md" && cmp -s "$ROOT/SKILL.md" "$d/hivelan/SKILL.md"
    echo "已放好说明书：${d/#$HOME/~}/hivelan"
  fi
done

# ---------- 5. 启动，并确认跑起来的是新版本 ----------
"$HV" up
RUNNING=$("$HV" status -json | sed -n 's/.*"version":"\([^"]*\)".*/\1/p' | head -1)
if [ "hivelan ${RUNNING}" != "$NEWVER" ]; then
  echo "出错了：启动后运行的版本是「${RUNNING:-没有}」，不是刚装的 ${NEWVER}"
  false
fi
trap - ERR
echo "装好了。"
