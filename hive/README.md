# 让几台电脑一起干活

平时用来指挥的电脑叫蜂王，接活的电脑叫工蜂。目前只适用于自己管理、彼此信任的 Mac。工蜂之间可以互相访问，请先确认你愿意让它们连在一起。

1. 在主力机上装好并连接 [Tailscale](https://tailscale.com/download/mac)。把最新版 Orca 拖进“应用程序”，从那里打开，在本机 Codex 聊天里发仓库链接，说“帮我安装 HiveLAN，接入一台电脑，再带我练习一次。”
2. 助手安装后会引导你生成一串钥匙。只粘贴到主力机的弹窗里，别发到聊天里。
3. 把助手给的一整行邀请粘到新电脑的“终端”里，回车后按提示输入那台电脑的开机密码。这会打开远程登录。邀请一小时内有效，只能用一次，请勿转发。看到“准备好了”，回主力机说“好了”。
4. 助手会传文件并告诉你进度。按提示打开设备代码登录，在主力机的授权网页输入验证码，只确认自己发起的登录。
5. 助手会在 Orca 里连接工蜂。按提示确认权限，等“main-蜂王”窗口打开，就能练习第一次分工。以后想加电脑，直接说“再接入一台电脑”。

## 给助手的安装步骤

先读 [蜂王操作说明](SKILL.md)。下行仍有占位符时停止。安装成功后立即读 `~/.agents/skills/hive/SKILL.md`，按它核实钥匙、需要时打开弹窗，再发邀请。

```bash
( d=$(mktemp -d) || exit 1; trap 'rm -rf "$d"' EXIT; u='https://github.com/chenccc1001/HiveLAN/releases/download/hive-0.2.0/hive-0.2.0.tar.gz'; for url in "https://gh-proxy.com/$u" "$u"; do if { curl -qfsSL --proto '=https' --connect-timeout 15 --max-time 180 -o "$d/pkg" "$url" && h=$(shasum -a 256 <"$d/pkg") && [ "${h%% *}" = 'f2e9c55c1a969e23491274fd98b8b4a5313a08599eab45ccd30c25bfc930763b' ] && tar -xzf "$d/pkg" -C "$d"; } 2>>"$d/download.log"; then /bin/bash "$d/hive/install.sh"; exit $?; fi; done; echo '暂时没装上。请稍后说“重试安装”。' >&2; exit 1 )
```

安装和接入流程已在临时目录模拟，真实双机接入和分工尚未实测。
