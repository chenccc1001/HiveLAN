#!/bin/bash
# macOS：把 Tailscale 网卡的 MTU 固定为较小的值（默认 1200），修复"小数据正常、大数据卡死"。
# 诊断方法和原因见 docs/04-排障.md 的 MTU 一节。只在确认有这个问题的机器上装。
#
# 用法：sudo bash scripts/install-tailscale-mtu.sh [MTU]      # 默认 1200
# 卸载：sudo launchctl bootout system/local.hivelan.tailscale-mtu
#       sudo rm /Library/LaunchDaemons/local.hivelan.tailscale-mtu.plist /usr/local/sbin/hivelan-tailscale-mtu.sh
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "请用 sudo 运行"; exit 1; }

MTU=${1:-1200}
[[ $MTU =~ ^[0-9]+$ ]] && [ "$MTU" -ge 1000 ] && [ "$MTU" -le 1500 ] || { echo "MTU 应在 1000~1500 之间"; exit 1; }

LABEL=local.hivelan.tailscale-mtu
SCRIPT=/usr/local/sbin/hivelan-tailscale-mtu.sh
PLIST=/Library/LaunchDaemons/$LABEL.plist

mkdir -p /usr/local/sbin
cat > "$SCRIPT" <<S
#!/bin/bash
# 找到地址在 100.64.0.0/10（Tailscale 网段）的 utun 网卡，MTU 不对就改回 $MTU
for i in \$(ifconfig -l); do
  case \$i in utun*) ;; *) continue;; esac
  if ifconfig "\$i" | grep -qE 'inet 100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.'; then
    ifconfig "\$i" | grep -q 'mtu $MTU' || ifconfig "\$i" mtu $MTU
  fi
done
S
chmod 755 "$SCRIPT"

cat > "$PLIST" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$SCRIPT</string></array>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>30</integer>
</dict></plist>
P
chown root:wheel "$PLIST"
launchctl bootout "system/$LABEL" 2>/dev/null || true
launchctl bootstrap system "$PLIST"
sleep 2
ifconfig | grep -B1 'inet 100\.' | grep -o 'utun[0-9]*.*mtu [0-9]*' || echo "没找到 Tailscale 网卡（Tailscale 没开？）"
echo "完成：每 30 秒检查一次，保持 MTU=$MTU"
