<p align="center">
  <img src="docs/assets/hive-story.svg?v=5" width="100%" alt="每个蜂巢格代表一台 Mac。蜂王把任务分给各台 Mac 上的工蜂，蜂蜜越多，电脑越忙。" /><br />
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=2" />
    <img src="docs/assets/wordmark-light.svg?v=2" width="360" alt="HiveLAN" />
  </picture>
</p>

<h3 align="center">一台电脑指挥，几台电脑一起干活</h3>

<p align="center"><sub>技术上：用 Tailscale + SSH 把另一台 Mac 接进 Orca，在主力电脑的 Codex 对话里给它派活。</sub></p>

<p align="center">
  <a href="#开始"><img src="docs/assets/btn-start.svg?v=1" height="52" alt="接入另一台 Mac" /></a>
  <a href="#以后怎么用"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/btn-more-dark.svg?v=1" /><img src="docs/assets/btn-more.svg?v=1" height="52" alt="看看能做什么" /></picture></a>
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=%E5%86%85%E6%B5%8B&labelColor=3a4158&color=eda94a&style=flat-square" /><img alt="内测版本" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=%E5%86%85%E6%B5%8B&labelColor=1d2233&color=eda94a&style=flat-square" /></picture></a>
  <picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/%E7%B3%BB%E7%BB%9F-macOS-f3e6cc?labelColor=3a4158&style=flat-square&logo=apple&logoColor=white" /><img alt="系统：macOS" src="https://img.shields.io/badge/%E7%B3%BB%E7%BB%9F-macOS-f3e6cc?labelColor=1d2233&style=flat-square&logo=apple&logoColor=white" /></picture>
  <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-MIT-f3e6cc?labelColor=3a4158&style=flat-square" /><img alt="MIT 许可" src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-MIT-f3e6cc?labelColor=1d2233&style=flat-square" /></picture></a>
  &nbsp;<sup><a href="README_EN.md">English</a></sup>
</p>

<br>

## 适合谁

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/who-for-mobile-dark.svg?v=1" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/who-for-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/who-for-mobile.svg?v=1" />
    <img src="docs/assets/who-for.svg?v=3" width="100%" alt="让几台电脑分头干活，用上闲置的 Mac，给主力电脑减轻负担。" />
  </picture><br />
  <sub>目前只支持 Mac 上的 Codex，图中其他 AI 图标仅作示意。</sub>
</p>

- **好几台电脑一起用**：让几台 Mac 分头做事，结果都回到一个对话里。
- **闲置电脑别吃灰**：让旧 Mac 跑一遍测试，只报回没通过的项目。
- **给主力电脑减负**：大文件直接在另一台处理，不用搬回主力电脑。

主力电脑上的 Codex 是**蜂王**，负责派活、核对结果。其他 Mac 上的 Codex 是**工蜂**，做完就报回来。

<br>

## 开始

> [!NOTE]
> 内测中。安装和接入已在模拟环境测过，两台真 Mac 的全流程尚未实测。卡住了先告诉主力电脑上的 Codex，也欢迎[反馈问题](https://github.com/chenccc1001/HiveLAN/issues)。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/start-steps-mobile-dark.svg?v=2" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/start-steps-dark.svg?v=2" />
    <source media="(max-width: 600px)" srcset="docs/assets/start-steps-mobile.svg?v=2" />
    <img src="docs/assets/start-steps.svg?v=5" width="100%" alt="在主力电脑发一句话，到另一台 Mac 粘贴一行邀请，再回主力电脑看蜂王第一次派活。" />
  </picture>
</p>

**出发前检查：**

- [ ] **主力电脑**：装好 [Tailscale](https://tailscale.com/download/mac)，登录并连接。它个人使用免费，让两台 Mac 隔着路由器也能找到对方。另一台不用自己装。
- [ ] **主力电脑**：下载 Orca（[Apple 芯片版](https://github.com/stablyai/orca/releases/latest/download/orca-macos-arm64.dmg) · [Intel 芯片版](https://github.com/stablyai/orca/releases/latest/download/orca-macos-x64.dmg)，是哪种芯片看苹果菜单 →「关于本机」），打开下载的文件，把 Orca 拖进「应用程序」，再从那里打开。它是免费开源的桌面应用，能在一个窗口里开好几个 AI 对话。
- [ ] **主力电脑**：在 Orca 里能和 Codex 聊天。第一次打开时按引导选「聊天界面」，默认智能体选 Codex，再添加一个项目（随便选一个空文件夹）。聊天页提示「安装 Codex」就点安装，提示「登录」就用 ChatGPT 账号登录。发一句“你好”能收到回复，就准备好了。
- [ ] **另一台 Mac**：用管理员账号登录（「系统设置 → 用户与群组」里，你的名字下面写着“管理员”），浏览器能打开 chatgpt.com。
- [ ] **两台都要**：联网，别让它们睡眠。

> [!IMPORTANT]
> **只接入自己管理、彼此信任的电脑。** 接入会打开另一台 Mac 的「远程登录」，之后主力电脑能控制它。AI 在那台 Mac 上读写文件时，可能不会每次都问你。[接入后另一台 Mac 会开放什么](hive/README.md#接入后另一台-mac-会开放什么)

### 1. 主力电脑发一句话

在 Orca 里打开刚才那个 Codex 聊天。找不到就点顶部标签栏的「＋」→ Codex，选聊天，别选带「(CLI)」的。

**复制这句话，发给主力电脑上的 Codex：**

```text
帮我安装 HiveLAN，接入一台电脑，再带我练习一次：https://github.com/chenccc1001/HiveLAN
```

Codex 会请你点几次批准，然后弹出邀请窗口。点「复制邀请」，再去另一台 Mac。两台登录同一个 Apple ID 时，到那边可以直接粘贴；不是的话，按第 2 步「粘贴不出来」的办法传过去。

邀请一小时内有效，只能用一次。只给你自己的另一台 Mac 用，别发给别人。

**看到「复制邀请」弹窗就对了。**

<details>
<summary>对话说需要一把「管理钥匙」</summary>

主力电脑还没有可用的钥匙时才会出现。打开 [Tailscale 钥匙页](https://login.tailscale.com/admin/settings/keys)，找到「API access tokens」，点「Generate access token」，其他选项保持默认。复制钥匙，只粘进主力电脑的弹窗，别发到聊天里。

</details>

### 2. 另一台粘贴一行

在另一台 Mac 按 <kbd>⌘</kbd> + <kbd>空格</kbd>，搜「终端」并打开。按 <kbd>⌘</kbd> + <kbd>V</kbd> 粘贴整行邀请，再按 <kbd>回车</kbd>。

按提示输入这台 Mac 的开机密码。输入时屏幕上什么都不显示，这是正常的，照常输完按 <kbd>回车</kbd>。输错会提示「密码不对，请再试一次。」，重输即可。

**终端显示「准备好了」就对了，回主力电脑看进度。**

<details>
<summary>按 <kbd>⌘</kbd> + <kbd>V</kbd> 粘贴不出来</summary>

两台 Mac 没登录同一个 Apple ID 时，常会这样。主力电脑的对话里会单独列出整行邀请。把这一整行私下传到这台 Mac，比如存成纯文本文件，用「隔空投送」或 U 盘传过去（这几种传法尚未实测）。别发到群里或公开的地方。传过来后复制整行，粘进「终端」。

</details>

<details>
<summary>终端让你打开「远程登录」</summary>

打开「系统设置 → 通用 → 共享」，打开「远程登录」，点旁边的 ⓘ，确认允许当前账号登录。再回到刚才的「终端」，按 <kbd>回车</kbd>。

</details>

<details>
<summary>终端说「这台电脑已装了 Tailscale」</summary>

接入程序会在这里停下，不再往下装。回主力电脑，把这句话告诉 Codex。

</details>

<details>
<summary>主力电脑的对话说「我先暂停等候」</summary>

等另一台的「终端」显示「准备好了」，再回原来的对话说「继续」。没看到这句话就不用回复，Codex 会自己等。

</details>

### 3. 看第一次派活

回到主力电脑，按提示确认 Orca 的权限和首次连接。Codex 会打开新对话「main-蜂王」，自动派一次练习：工蜂只看一眼练习文件夹，报回里面的文件名。这次练习会用到工蜂那台 Mac 上登录的 Codex 账号额度。

**看到「第一次派活成功」就对了。**

<details>
<summary>主力电脑弹出「登录工蜂 Codex」</summary>

另一台还没登录 Codex 时才会出现。

1. 打开 [ChatGPT 安全设置](https://chatgpt.com/settings/security)，在「应用安全」里打开「设备代码登录」。已打开就跳过。
2. 在弹窗点「获取验证码」，再点「复制并打开授权页」。在网页里按 <kbd>⌘</kbd> + <kbd>V</kbd> 粘贴验证码，只确认自己发起的登录。

</details>

<details>
<summary>Codex 请你给 Orca Computer Use 打开权限</summary>

Codex 要替你在 Orca 里填好工蜂的连接资料，为此需要一项系统权限。它说缺哪一项，就打开「系统设置 → 隐私与安全性」，点进那一项（「辅助功能」或「录屏与系统录音」，较早的系统叫「屏幕录制」），为 Orca Computer Use 打开开关。不想给也行，Codex 会改成一格一格教你手填。

</details>

<br>

## 以后怎么用

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/chat-demo-mobile-dark.svg?v=2" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/chat-demo-dark.svg?v=2" />
    <source media="(max-width: 600px)" srcset="docs/assets/chat-demo-mobile.svg?v=2" />
    <img src="docs/assets/chat-demo.svg?v=5" width="100%" alt="「main-蜂王」派工蜂找卡，工蜂报回卡片名，蜂王核对成功。接着，你可以在同一个窗口交代下一件事。" />
  </picture><br />
  <sub>示意动画。真实对话在 Orca 的「main-蜂王」窗口里。</sub>
</p>

**项目文件不会自动同步。** 要跑测试或检查说明书，先在工蜂那台 Mac 上准备好项目文件和工具。

在「main-蜂王」里这样说就行。第一台工蜂默认叫 a，下一台叫 b，名字不同就换成你的。

- 「请工蜂 a 分两路同时做：一路告诉我练习文件夹叫什么，一路数数里面有几个文件。」<br>→ 工蜂 a 上同时开两个 Codex，各做一件。蜂王核对两份结果，再一起告诉你。

- 「让工蜂 a 跑一遍项目的测试，只告诉我哪些没通过。」<br>→ 测试在工蜂 a 那台 Mac 上跑。蜂王只把没通过的项目转告你。

- 「请工蜂 a 分两路检查说明书：一路找错别字，一路找读不懂的地方。」<br>→ 两路同时看同一份说明书。蜂王把两份意见合在一起给你。

派活时可以指定模型和思考强度，比如「请工蜂 a 用〈模型名〉，思考强度高一点」。不知道选哪个，也可以交给蜂王选。想再加一台，就说「再接入一台电脑」。

<br>

## 常见问题

<details>
<summary><b>需要多份订阅吗？</b></summary>

不需要。HiveLAN 免费开源。工蜂干活会用到它那台 Mac 上登录的 Codex 账号额度。几台 Mac 用同一账号，就共用这份额度。

</details>

<details>
<summary><b>卡住了怎么办？</b></summary>

回主力电脑，告诉 Codex 在哪台电脑、哪一步停住了。比如「我在另一台 Mac，卡在打开远程登录这一步。」[反馈问题](https://github.com/chenccc1001/HiveLAN/issues)前请遮住密码、钥匙、邀请、验证码和个人信息。

</details>

<details>
<summary><b>怎么移除一台 Mac？</b></summary>

等任务结束后，对 Codex 说「请移除工蜂 a」，把 a 换成实际名称。项目文件会保留。「远程登录」不会自动关，Orca 和 Tailscale 里的设备记录也要自己删，见[详细步骤](hive/README.md#接入后另一台-mac-会开放什么)。

</details>

<br>

> 给 AI 助手：请先读 [hive/SKILL.md](hive/SKILL.md)，按它的步骤从安装一直做到打开练习窗口。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/footer-dark.svg?v=1" />
    <img src="docs/assets/footer-light.svg?v=1" width="100%" alt="" />
  </picture>
</p>

<p align="center"><a href="#开始">回到开始</a> · <a href="hive/README.md">详细步骤</a> · <a href="docs/00-设计-v3.md">设计说明</a> · <a href="https://github.com/chenccc1001/HiveLAN/issues">反馈问题</a></p>

<p align="center"><sub>HiveLAN 是独立开源项目，与所提产品无官方关联。图标归各自权利人所有。以 <a href="LICENSE">MIT 许可</a>发布。</sub></p>
