#!/bin/bash
# HiveLAN 安装（macOS）。一般不用手动运行：把那句话发给你的 Codex / Claude Code，它会照 SKILL.md 来装。
#   指挥电脑：bash scripts/install.sh
#   帮手电脑：bash scripts/install.sh --invite HL1.xxxx   （邀请从指挥电脑的网页上复制）
#
# 重装、升级都用它。换程序之前出错：什么都没动。换程序之后出错：停掉新的、把原来的程序和设置放回去、重新启动。
# 原来的程序和设置会先备份到 ~/.hivelan/install-backup-时间/；尝试恢复后会说明结果，恢复失败时备份还在那里。
set -uo pipefail

say() { printf '%s\n' "$*"; }
die() { say "出错了：$*"; exit 1; }

INVITE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --invite|--pair)
      if [ $# -lt 2 ] || [ -z "${2}" ] || [ "${2#--}" != "${2}" ]; then
        say "出错了：${1} 后面要跟邀请（从指挥电脑的网页上复制）"; exit 2
      fi
      INVITE="${2}"; shift 2 ;;
    *) say "出错了：不认识的参数 ${1}"; exit 2 ;;
  esac
done
[ "$(uname -s)" = "Darwin" ] || { say "出错了：HiveLAN 目前只支持 macOS"; exit 2; }
[ -z "${HIVELAN_JOB:-}" ] || { say "出错了：这是别的电脑派来的活，不能在活里安装或重装 HiveLAN"; exit 2; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)" || die "找不到安装文件夹"
BIN="$HOME/.local/bin"
HV="$BIN/hivelan"
STATE="${HIVELAN_HOME:-$HOME/.hivelan}"
GOVER=1.27.5 # 需要下载时用这个版本（不低于 go.mod 里要求的）
mkdir -p "$STATE" "$BIN" || die "建不了文件夹 $STATE"
chmod 700 "$STATE" 2>/dev/null || say "（提醒：没能把设置文件夹设成只有你能看，里面有配对密钥）"
TMP="$(mktemp -d)" || die "建不了临时文件夹"

# 同一时间只能有一个安装在跑（按要替换的程序加锁：用不同设置文件夹的两个安装也不会同时替换它）
LOCK="$BIN/.hivelan-install.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  rm -rf "$TMP"
  die "另一个 HiveLAN 安装正在进行。等它结束再试（如果确定没有，删掉 ${LOCK/#$HOME/~} 再试）。"
fi
cleanup() { rm -rf "$TMP"; rmdir "$LOCK" 2>/dev/null; }
trap cleanup EXIT

# ---------- 1. 找一个够新的 Go（编译用） ----------
NEED=$(sed -n 's/^go \([0-9.]*\).*/\1/p' "$ROOT/hivelan/go.mod" | head -1)
[ -n "$NEED" ] || die "读不到 go.mod 要求的 Go 版本"
ver_ge() { # $1 >= $2 ?（只比数字段）
  awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".");
    for (i = 1; i <= 3; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 } exit 0 }'
}
go_ok() {
  [ -x "$1" ] || return 1
  local v
  v=$("$1" env GOVERSION 2>/dev/null) || return 1
  v=${v#go}; v=${v%%[!0-9.]*}
  [ -n "$v" ] && ver_ge "$v" "$NEED"
}
GO=""
for cand in "$(command -v go || true)" "$HOME/.local/go/bin/go" "$STATE/go/bin/go"; do
  if [ -n "$cand" ] && go_ok "$cand"; then GO="$cand"; break; fi
done
if [ -z "$GO" ]; then
  # 没有合适的 Go：下载官方 Go 放进 ~/.hivelan/go（只给编译用，不改你的系统），并核对官方校验值
  ARCH=$(uname -m); [ "$ARCH" = "x86_64" ] && ARCH=amd64
  PKG="go${GOVER}.darwin-${ARCH}.tar.gz"
  say "正在下载编译工具（Go ${GOVER}，约 70MB，只需一次）…"
  if ! curl -fsSL "https://dl.google.com/go/${PKG}.sha256" -o "$TMP/go.sha256" ||
     ! curl -fL --progress-bar "https://dl.google.com/go/${PKG}" -o "$TMP/go.tgz"; then
    die "下载失败。如果你在用代理软件，打开它的「系统代理」再试一次。"
  fi
  WANT=$(tr -d ' \n' < "$TMP/go.sha256")
  GOT=$(shasum -a 256 "$TMP/go.tgz" | cut -d' ' -f1)
  [ -n "$WANT" ] && [ "$WANT" = "$GOT" ] || die "下载的文件校验不对（可能被网络篡改），没有安装。"
  mkdir -p "$TMP/goroot" || die "建不了临时文件夹"
  tar -xzf "$TMP/go.tgz" -C "$TMP/goroot" || die "解压编译工具失败"
  go_ok "$TMP/goroot/go/bin/go" || die "下载的编译工具运行不了"
  rm -rf "$STATE/go.prev"
  if [ -d "$STATE/go" ]; then mv "$STATE/go" "$STATE/go.prev" || die "换不了旧的编译工具"; fi
  if ! mv "$TMP/goroot/go" "$STATE/go"; then
    [ -d "$STATE/go.prev" ] && mv "$STATE/go.prev" "$STATE/go"
    die "放不下编译工具"
  fi
  rm -rf "$STATE/go.prev"
  GO="$STATE/go/bin/go"
fi

# ---------- 2. 编译到临时位置，先检查（这时还没动原来的） ----------
say "正在编译（第一次要下载依赖，可能要几分钟）…"
REV=$(git -C "$ROOT" rev-parse --short=12 HEAD 2>/dev/null || echo nogit)
[ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ] || REV="${REV}-dirty"
BUILD="${REV}-$(date +%Y%m%d%H%M%S)"
(cd "$ROOT/hivelan" && "$GO" build -trimpath -ldflags "-s -w -X main.build=${BUILD}" -o "$TMP/hivelan" .) || die "编译失败（上面有原因）。原来的 HiveLAN 没有动。"
REPO=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)
ARGS=()
[ -n "$REPO" ] && ARGS+=(--repo "$REPO")
[ -n "$INVITE" ] && ARGS+=(--invite "$INVITE")

# ---------- 3. 备份 → 检查 → 停 → 换 → 启动 → 确认；换之后出错就恢复 ----------
BK="$STATE/install-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BK" && chmod 700 "$BK" || die "建不了备份文件夹"
HAD_OLD=0
HAD_CFG=0
[ -f "$STATE/config.json" ] && HAD_CFG=1
if [ -x "$HV" ]; then
  cp -p "$HV" "$BK/hivelan" || die "备份原来的程序失败，没有继续"
  HAD_OLD=1
fi
if [ -f "$STATE/config.json" ]; then
  cp -p "$STATE/config.json" "$BK/config.json" || die "备份原来的设置失败，没有继续"
fi
# 邀请过期、这台已经是别人的帮手、正在干活等，在这里就报出来（只检查，不改设置）
"$TMP/hivelan" init --check ${ARGS[@]+"${ARGS[@]}"} || die "检查没通过（原因见上）。原来的 HiveLAN 没有动。"

PORT=$(sed -n 's/.*"web_port": *\([0-9][0-9]*\).*/\1/p' "$STATE/config.json" 2>/dev/null | head -1)
PORT=${PORT:-7788}
port_busy() { nc -z 127.0.0.1 "$PORT" >/dev/null 2>&1; }
wait_port_free() { for _ in $(seq 1 40); do port_busy || return 0; sleep 0.5; done; return 1; }
running_build() { "$HV" status -build 2>/dev/null | head -1; }
WAS_RUNNING=0
# 原来在运行吗？（用带口令的状态查询判断，不是只看端口：别的程序占着端口不算）恢复时按原样，原来停着的不替你启动
if [ "$HAD_OLD" = 1 ] && "$HV" status -json >/dev/null 2>&1; then WAS_RUNNING=1; fi

restore() {
  say "安装没完成，正在恢复原来的 HiveLAN…"
  "$HV" down >/dev/null 2>&1
  if ! wait_port_free; then
    say "恢复失败：新装的 HiveLAN 停不下来。原来的程序和设置都在 ${BK/#$HOME/~}/，可以重启电脑后再运行一次安装。"
    exit 1
  fi
  local ok=1
  if [ "$HAD_OLD" = 1 ]; then
    { cp -p "$BK/hivelan" "$BIN/.hivelan.restore" && mv "$BIN/.hivelan.restore" "$HV"; } || ok=0
  fi
  if [ -f "$BK/config.json" ]; then
    { cp -p "$BK/config.json" "$STATE/.config.restore" && mv "$STATE/.config.restore" "$STATE/config.json"; } || ok=0
  elif [ "$HAD_CFG" = 0 ] && [ -f "$STATE/config.json" ]; then
    mv "$STATE/config.json" "$BK/config.json.new-from-failed-install" || ok=0 # 原来没有设置：这次新建的移开，下次重装不受它影响
  fi
  if [ "$ok" = 1 ] && [ "$HAD_OLD" = 1 ] && [ "$WAS_RUNNING" = 0 ]; then
    say "已恢复原来的程序和设置（原来就没在运行，保持停止）。"
  elif [ "$ok" = 1 ] && [ "$HAD_OLD" = 1 ]; then
    if "$HV" up >/dev/null 2>&1; then
      say "已恢复原来的版本，照常运行。"
    else
      say "原来的程序和设置已放回，但启动没成功：在终端运行 hivelan up 试试。"
    fi
  elif [ "$ok" = 1 ]; then
    rm -f "$HV"
    say "已停下并移除新装的程序（这台原来没有 HiveLAN）。"
  else
    say "恢复失败：原来的程序和设置都在 ${BK/#$HOME/~}/，没有删。"
  fi
  exit 1
}

if [ "$HAD_OLD" = 1 ]; then "$HV" down >/dev/null 2>&1; fi
if ! wait_port_free; then
  [ "$HAD_OLD" = 1 ] && [ "$WAS_RUNNING" = 1 ] && "$HV" up >/dev/null 2>&1
  die "端口 ${PORT} 还被占着（旧的 HiveLAN 没停下来，或别的程序在用）。没有做任何改动。"
fi

# 从这里开始改动了这台电脑：任何一步失败都恢复
cp "$TMP/hivelan" "$BIN/.hivelan.new" || restore
mv "$BIN/.hivelan.new" "$HV" || restore
say "已安装到 ~/.local/bin/hivelan（$("$HV" version)）"
"$HV" init ${ARGS[@]+"${ARGS[@]}"} || restore
"$HV" up || restore
GOTB=""
for _ in $(seq 1 20); do GOTB=$(running_build); [ -n "$GOTB" ] && break; sleep 0.5; done
if [ "$GOTB" != "$BUILD" ]; then
  say "出错了：启动后运行的是「${GOTB:-没有在运行}」，不是刚装的 ${BUILD}"
  restore
fi

# 装好了：只留最近 3 份备份
ls -1d "$STATE"/install-backup-* 2>/dev/null | sort -r | tail -n +4 | while read -r old; do rm -rf "$old"; done

# ---------- 4. 让这台电脑上的 AI 以后自己会派活：放一份说明书（skill；失败不影响使用） ----------
put_skill() { # 先复制到临时文件、核对无误再换上（复制到一半失败也不会留下半个说明书）
  mkdir -p "$1/hivelan" && cp "$ROOT/SKILL.md" "$1/hivelan/.SKILL.md.new" && cmp -s "$ROOT/SKILL.md" "$1/hivelan/.SKILL.md.new" &&
    mv "$1/hivelan/.SKILL.md.new" "$1/hivelan/SKILL.md" && say "已放好说明书：${1/#$HOME/~}/hivelan"
}
if [ -d "$HOME/.claude" ]; then put_skill "$HOME/.claude/skills" || say "（Claude 的说明书没放上，不影响使用）"; fi
if [ -d "$HOME/.codex" ] || [ -d "$HOME/.agents" ] || [ -d "$HOME/.gemini" ]; then # Codex 和 Antigravity 都读 ~/.agents/skills
  # 老版本还放过一份在 ~/.codex/skills：Codex 会读到两份。新的放好、核对无误后，才把旧的那份移到废纸篓
  OLDSK="$HOME/.codex/skills/hivelan"
  if ! put_skill "$HOME/.agents/skills" || ! cmp -s "$ROOT/SKILL.md" "$HOME/.agents/skills/hivelan/SKILL.md"; then
    say "（Codex 的说明书没放上，不影响使用）"
  elif [ -f "$OLDSK/SKILL.md" ] && grep -q '^name: hivelan' "$OLDSK/SKILL.md"; then
    mv "$OLDSK" "$HOME/.Trash/hivelan-skill-$(date +%Y%m%d%H%M%S)" 2>/dev/null && say "已移走旧位置的说明书（在废纸篓里）"
  fi
fi
say "装好了。（说明书没放上的话，不影响使用：你的 AI 可以直接读仓库里的 SKILL.md）"
