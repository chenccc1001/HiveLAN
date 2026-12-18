# 连接蜂巢

几台电脑像散落的蜂巢格子。连起来，它们就拼成了一个蜂巢。中间是蜂王，也就是你平时打开 Codex 的主力机。其他电脑是接活的工蜂。你只要对蜂王说“把这个项目交给另一台电脑做”，就能留在原来的对话里看进度、接着提要求、拿回结果。

这是 HiveLAN 第 1 级的用法，面向自己的 Mac。**只连接彼此信任的电脑。** 工蜂可以互相访问，一台出问题就可能波及其他工蜂。蜂王主动去联系它们，本机不用打开远程登录。

## 第一次用

1. 在主力机装好[官方 Tailscale](https://tailscale.com/download/mac)，打开、登录并连接。只登录网页还不够。
2. 请在主力机上安装 HiveLAN。

```bash
( d=$(mktemp -d) || exit 1; trap 'rm -rf "$d"' EXIT; u='<URL>'; for url in "https://gh-proxy.com/$u" "$u"; do if curl -qfsSL --proto '=https' --connect-timeout 15 --max-time 180 -o "$d/pkg" "$url" && h=$(shasum -a 256 <"$d/pkg") && [ "${h%% *}" = '<SHA256>' ] && tar -xzf "$d/pkg" -C "$d"; then /bin/bash "$d/hive/install.sh"; exit $?; fi; done; echo '暂时没装上。请稍后说“重试安装”。' >&2; exit 1 )
```
3. 安装时可能需要你批准一次。以后蜂王命令可以免确认在 Codex 沙箱外运行，包括发送项目、添加和移除工蜂。不用重启 Codex，直接接着说“继续设置 HiveLAN”。
4. 打开 [Tailscale 钥匙页](https://login.tailscale.com/admin/settings/keys)，在 **API access tokens** 下点 **Generate access token**。把令牌交给蜂王，它用 `~/.local/bin/hive token` 验证并保存在本机，以后就能自己发邀请。

令牌能管理你的网络，请像密码一样保管。发到聊天里可能留下记录。想避开聊天记录，可以在主力机终端运行下面这行，看到提示后粘贴令牌并回车。输入时屏幕不显示字符。验证时令牌仍会短暂出现在本机进程参数里。

```bash
bash -c 'read -r -s -p "粘贴令牌后回车：" token && echo && "$HOME/.local/bin/hive" token "$token"'
```

## 加一台电脑

第一次添加前，先用浏览器打开网页版 https://chatgpt.com/settings/security （Codex App 和 ChatGPT App 里没有这个开关），往下翻到“应用安全”，打开“为 Codex、Excel、PowerPoint 和 Word 启用设备代码登录”。如果新电脑是笔记本，请接上电源、保持开盖，设置为接电时不自动睡眠，以免派活时连不上。

告诉蜂王“加一台电脑，叫 a”。把它给你的一行命令私下传到新电脑，粘贴进终端，按回车，在新电脑上输入开机密码。这会让新电脑入网并开启远程登录。邀请只能用一次，一小时后失效。

如果终端没有“完全磁盘访问权限”，自动开启远程登录可能会失败。按提示在新电脑的“系统设置 → 通用 → 共享 → 远程登录”里打开开关，确认“允许访问”包含当前用户，然后回到终端按回车。

等新电脑显示 `HIVE-JOIN-OK`，回到蜂王说“好了”。蜂王会用 `~/.local/bin/hive add a` 验证能否登录。成功后，蜂王会给你 Codex 登录网址和验证码。在主力机浏览器里完成授权，蜂王就能派一个小活试试。

## 以后直接说

| 你说 | 蜂王会做什么 |
| --- | --- |
| 哪台电脑空着？ | 查看连接和忙闲情况 |
| 把这个项目放到 a 上，帮我查一下测试失败的原因 | 把项目和提交历史发过去，返回活编号 |
| 做得怎么样了？ | 查这个活的状态和最新回复 |
| 让它接着修，再跑一遍测试 | 接着原对话干活，测试在工蜂上跑 |
| 拿回来 | 单独保存改动，检查后问你是否合并 |
| 移除 a | 清理连接和设置，保留项目仓库 |

派活前请确认整个项目历史都能交给那台电脑。有未提交的修改时，可以先提交，或告诉蜂王“把当前改动也一起发过去”。蜂王会在派活时加上 `--include-uncommitted`，发送临时快照，其中也包括 Git 尚未跟踪且未忽略的新文件。本机分支、暂存区和工作目录保持原样。蜂王不会在主力机上运行工蜂写的代码。

## 更新和卸载

更新仓库后可再次运行安装脚本，再让蜂王运行 `~/.local/bin/hive update` 更新工蜂。安装脚本按 GitHub 的 origin 和当前提交生成入网脚本下载地址。如果本地记录的 origin 分支都不包含当前提交，安装会停止。请先运行 `git fetch origin` 刷新记录，确认使用已推送的版本后重试。

请确保工蜂能访问该版本的入网脚本、安装包和校验清单。安装包和校验清单需要发布在对应的 `tailscale-<版本>` 标签下。

卸载前先取回需要的结果、逐台移除工蜂。然后在仓库根目录运行 `bash hive/install.sh --uninstall`，重启 Codex。卸载会清除本机蜂王的钥匙、令牌、记录、程序、说明书和专用规则，保留 `~/hive/` 下的项目。请到 Tailscale 后台撤销不再用的令牌并移除旧设备。

## 验证范围

- 本机入口是 `~/.local/bin/hive`，程序和设置在 `~/.hive/`。[个人说明书](https://developers.openai.com/codex/skills/)放在 `~/.agents/skills/hive/SKILL.md`。[免确认规则](https://developers.openai.com/codex/rules/)默认放在 `~/.codex/rules/hive.rules`，设置过 `CODEX_HOME` 时跟随该目录。
- [Codex App 沿用 CLI 配置](https://openai.com/index/introducing-the-codex-app/)。安装器会在说明书和规则里写入入口的绝对路径。规则只匹配该路径下的公开子命令，单写 `hive` 不会匹配。规则仍属实验功能，更严格的规则有优先权。
- 已在临时目录模拟安装、入网、服务恢复、重复安装和卸载，并用 Codex CLI 0.177.4 的 `codex execpolicy check` 验证规则匹配。可运行 `bash hive/tests/install_test.sh` 和 `bash hive/tests/join_test.sh` 复查。桌面 App、真实入网、授权和跨机派活尚未实测。
