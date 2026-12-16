#!/bin/bash
# 在本机（macOS）装一个开机自启、掉线自动重连的 SSH 隧道，让本机和对方的 Orca 后台互通。
#
# 用法：bash scripts/install-orca-link.sh <对方的 SSH 别名> [本机入口端口] [对方入口端口]
#   例：bash scripts/install-orca-link.sh hive-b            # 默认 16800 / 16801
#   本机 127.0.0.1:<本机入口端口> → 对方的 Orca 后台（6800）
#   对方 127.0.0.1:<对方入口端口> → 本机的 Orca 后台（6800）
#
# 前提：`ssh <别名> hostname` 已经能免密码执行。
# 卸载：launchctl bootout gui/$(id -u)/local.hivelan.orca-link.<别名>
#       mv ~/Library/LaunchAgents/local.hivelan.orca-link.<别名>.plist ~/.Trash/
set -euo pipefail

PEER=${1:?用法: $0 <对方的 SSH 别名> [本机入口端口] [对方入口端口]}
LOCAL_PORT=${2:-16800}
REMOTE_PORT=${3:-16801}
ORCA_PORT=6800

[[ $PEER =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "别名不合法：$PEER"; exit 1; }

echo "检查能否免密码登录 $PEER ..."
ssh -o BatchMode=yes -o ConnectTimeout=10 "$PEER" true || { echo "失败：先配好 SSH 钥匙（见 docs/02 第 2 步）"; exit 1; }

LABEL="local.hivelan.orca-link.$PEER"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
mkdir -p "$HOME/Library/LaunchAgents"

if [ -e "$PLIST" ]; then
  cp "$PLIST" "$PLIST.bak-$(date +%Y%m%d%H%M%S)"
fi

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/ssh</string><string>-N</string>
    <string>-o</string><string>BatchMode=yes</string>
    <string>-o</string><string>ExitOnForwardFailure=yes</string>
    <string>-o</string><string>ServerAliveInterval=20</string>
    <string>-o</string><string>ServerAliveCountMax=3</string>
    <string>-L</string><string>127.0.0.1:$LOCAL_PORT:127.0.0.1:$ORCA_PORT</string>
    <string>-R</string><string>127.0.0.1:$REMOTE_PORT:127.0.0.1:$ORCA_PORT</string>
    <string>$PEER</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
</dict></plist>
EOF

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
sleep 3

code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$LOCAL_PORT/" || true)
if [ "$code" = "404" ]; then
  echo "隧道已通：本机 127.0.0.1:$LOCAL_PORT → $PEER 的 Orca 后台"
else
  echo "隧道已装，但暂时没探测到对方的 Orca 后台（返回 ${code}）。确认对方 Orca 后台在运行，再看 docs/04-排障.md。"
fi
echo
echo "下一步：两边用 orca pair / orca environment add 互相配对（见 docs/02 第 4 步）。"
