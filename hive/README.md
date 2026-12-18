# 接入另一台 Mac，练习第一次分工

主力电脑上的 Codex 叫**蜂王**，其他电脑上的 Codex 叫**工蜂**。你在主力电脑上说想做什么，蜂王负责派活、核对结果。

只接入自己管理、彼此信任的 Mac。接入会在另一台 Mac 上打开「远程登录」。主力电脑能控制它，AI 可以读写那里的文件，可能不会逐次询问。

工蜂在同一个 Tailscale 网络里。HiveLAN 不给工蜂互相登录的钥匙，也不会给主力电脑开启「远程登录」。旧版留下的权限不会自动撤销，详见[安全待办](../docs/03-安全待办.md)。

## 主力电脑发一句话

1. 两台 Mac 都保持开机、联网，别让它们睡眠。另一台 Mac 要用管理员账号登录，能访问 OpenAI。如果它已经装了 Tailscale，请先告诉助手，接入程序会在这里停下。
2. 只在主力电脑上安装 [Tailscale](https://tailscale.com/download/mac)，登录并连接。把最新版 [Orca](https://github.com/stablyai/orca) 拖进「应用程序」，从那里打开。
3. 在主力电脑的 Orca 里打开本机 Codex 对话，把下面这句话发过去。

   ```text
   帮我安装 HiveLAN，接入一台电脑，再带我练习一次：https://github.com/chenccc1001/HiveLAN
   ```

   按提示批准操作。若需要管理钥匙，打开 [Tailscale 钥匙页](https://login.tailscale.com/admin/settings/keys)，找到「API access tokens」，点「Generate access token」。只把钥匙粘进主力电脑的弹窗，别发到聊天里。
4. 在邀请弹窗点「复制邀请」。若两台电脑不能互相粘贴，请私下把对话里的整行邀请传到另一台。邀请从首次生成起一小时内有效，只能用一次，请勿转发。

## 另一台粘贴一行

1. 按 ⌘ + 空格，搜「终端」并打开。按 ⌘ + V 粘贴整行邀请，按回车。如需密码，输入这台 Mac 的开机密码并按回车。输入时屏幕不会显示字符。
2. 如果提示手动打开「远程登录」，到「系统设置 → 通用 → 共享」打开它，点旁边的 ⓘ，确认允许当前账号登录。回到刚才的「终端」按回车。
3. 看到「准备好了。回主力电脑看进度就行，这个窗口可以关了。」就回主力电脑。助手会自己等、传文件、检查登录。只有原对话显示「我先暂停等候」时，才回复「继续」。

## 派出第一个任务

1. 工蜂已经登录 Codex 就跳过这一步。若提示需要登录，在 [ChatGPT 安全设置](https://chatgpt.com/settings/security)的「应用安全」里打开「设备代码登录」。在主力电脑弹窗点「获取验证码」，再点「复制并打开授权页」。按 ⌘ + V 把验证码粘到网页里，只确认自己发起的登录。
2. 助手把工蜂接到 Orca。按提示确认权限和首次连接。若只要求接入，到这里就结束。
3. 如果你要求练习，新对话「main-蜂王」会自动派活，用到工蜂的 Codex 额度。工蜂只报文件名，不读内容。蜂王会核对随机生成的示例卡名，完全一致才会说「工蜂 a 找到了〈名字〉，第一次派活成功。」

以后在「main-蜂王」里[交代任务](../README.md#以后怎么用)。项目文件不会自动同步。想再加一台，就说「再接入一台电脑」。

## 给助手的安装步骤

先读 [蜂王操作说明](SKILL.md)。下行仍有占位符时停止。安装成功后立即读 `~/.agents/skills/hive/SKILL.md`，按它核实钥匙、需要时打开弹窗，再发邀请。

```bash
( d=$(mktemp -d) || exit 1; trap 'rm -rf "$d"' EXIT; u='https://github.com/chenccc1001/HiveLAN/releases/download/hive-0.3.0/hive-0.3.0.tar.gz'; for url in "https://gh-proxy.com/$u" "$u"; do if { curl -qfsSL --proto '=https' --connect-timeout 15 --max-time 180 -o "$d/pkg" "$url" && h=$(shasum -a 256 <"$d/pkg") && [ "${h%% *}" = 'dcdc43a5226825929df489f6dc57113cef564cc4933879d84592239e6b01baf2' ] && tar -xzf "$d/pkg" -C "$d"; } 2>>"$d/download.log"; then /bin/bash "$d/hive/install.sh"; exit $?; fi; done; echo '暂时没装上。请稍后说“重试安装”。' >&2; exit 1 )
```

安装和接入流程已在临时目录模拟，真实双机接入和分工尚未实测。
