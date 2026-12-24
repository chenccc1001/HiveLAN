<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hive-story-dark.svg?v=7" />
    <img src="docs/assets/hive-story.svg?v=7" width="100%" alt="每个蜂巢格代表一台电脑。蜂王把任务分给各台电脑上的工蜂，蜂蜜越多，电脑越忙。" />
  </picture><br />
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=2" />
    <img src="docs/assets/wordmark-light.svg?v=2" width="360" alt="HiveLAN" />
  </picture>
</p>

<h3 align="center">一台电脑指挥，几台电脑一起干活</h3>

<p align="center"><sub>技术上：用 Tailscale + SSH 把另一台电脑接进 Orca，在主力电脑的 Codex 对话里给它派活。<a href="#原理">看原理图</a></sub></p>

<p align="center">
  <a href="#开始"><img src="docs/assets/btn-start.svg?v=2" height="52" alt="接入另一台电脑" /></a>
  <a href="#以后怎么用"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/btn-more-dark.svg?v=1" /><img src="docs/assets/btn-more.svg?v=1" height="52" alt="看看能做什么" /></picture></a>
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=%E5%86%85%E6%B5%8B&labelColor=3a4158&color=eda94a&style=flat-square" /><img alt="内测版本" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=%E5%86%85%E6%B5%8B&labelColor=1d2233&color=eda94a&style=flat-square" /></picture></a>
  <picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/%E7%B3%BB%E7%BB%9F-macOS%20%7C%20Windows-f3e6cc?labelColor=3a4158&style=flat-square" /><img alt="系统：macOS 和 Windows" src="https://img.shields.io/badge/%E7%B3%BB%E7%BB%9F-macOS%20%7C%20Windows-f3e6cc?labelColor=1d2233&style=flat-square" /></picture>
  <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-MIT-f3e6cc?labelColor=3a4158&style=flat-square" /><img alt="MIT 许可" src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-MIT-f3e6cc?labelColor=1d2233&style=flat-square" /></picture></a>
  <a href="README_EN.md"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/Read_in-English-eda94a?labelColor=3a4158&style=flat-square" /><img alt="Read in English" src="https://img.shields.io/badge/Read_in-English-eda94a?labelColor=1d2233&style=flat-square" /></picture></a>
</p>

<br>

## 适合谁

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/who-for-mobile-dark.svg?v=1" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/who-for-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/who-for-mobile.svg?v=1" />
    <img src="docs/assets/who-for.svg?v=3" width="100%" alt="让几台电脑分头干活，用上闲置的电脑，给主力电脑减轻负担。" />
  </picture><br />
  <sub>支持 Mac 和 Windows，目前只能用 Codex，图中其他 AI 图标仅作示意。</sub>
</p>

- 让几台电脑分头做事，结果都回到一个对话里。
- 让闲置的旧电脑跑一遍测试，只报回没通过的项目。
- 大文件直接在另一台处理，不用搬回主力电脑。
- Mac 和 Windows 混着用也行，谁当主力电脑都可以。
- HiveLAN 和 Orca 免费开源，Tailscale 个人免费，Codex 用你自己的 ChatGPT 账号。

Codex 是 OpenAI 的 AI 助手，能直接在电脑上读文件、改文件、跑程序。主力电脑上的那个是**蜂王**，负责派活、核对结果。其他电脑上的是**工蜂**，做完就报回来。

https://github.com/user-attachments/assets/7329d40d-ef99-45eb-9590-93d2e2ba5b53

<p align="center"><sub>30 秒介绍。默认静音，点小喇叭打开声音。放不出来就刷新页面。</sub></p>

<br>

## 开始

> [!NOTE]
> 内测中：从安装到第一次派活，已在 GitHub 的临时 Mac 和 Windows 上自动走通，两种电脑混着接也试过，其中 AI 和 Tailscale 账号是模拟的。家里的真电脑上，全流程尚未实测。电脑是英文界面的话，窗口和按钮也是英文，叫什么看[英文版](README_EN.md#start)。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/start-steps-mobile-dark.svg?v=3" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/start-steps-dark.svg?v=2" />
    <source media="(max-width: 600px)" srcset="docs/assets/start-steps-mobile.svg?v=3" />
    <img src="docs/assets/start-steps.svg?v=5" width="100%" alt="在主力电脑发一句话，到另一台电脑粘贴一行邀请，再回主力电脑看蜂王第一次派活。" />
  </picture>
</p>

**出发前检查：**

- [ ] 两台都联网。Mac 要 macOS 13.5 或更新版本。Windows 最好是 11，还在用 10 的话，先更新到最新。是笔记本的话，插上电源、别合盖子。
- [ ] 主力电脑装好 Tailscale（[Mac 版](https://tailscale.com/download/mac) · [Windows 版](https://tailscale.com/download/windows)），用苹果、微软或谷歌账号登录并连接。Mac 说它想用网络扩展时，点「打开系统设置」，在那里允许它；问 VPN 时点「允许」。它让两台电脑隔着路由器也能互相找到，个人免费。另一台别装，接入时会自动装上。
- [ ] 主力电脑装好 Orca。它是免费开源的桌面应用，一个窗口能开好几个 AI 对话。
  - Mac：下载 [Apple 芯片版](https://github.com/stablyai/orca/releases/latest/download/orca-macos-arm64.dmg)或 [Intel 芯片版](https://github.com/stablyai/orca/releases/latest/download/orca-macos-x64.dmg)（芯片看苹果菜单 →「关于本机」），打开下载的文件，把 Orca 拖进「应用程序」再打开。
  - Windows：下载[安装程序](https://github.com/stablyai/orca/releases/latest/download/orca-windows-setup.exe)，双击它，等几分钟，装好后 Orca 会自己打开。
  - 下载太慢或打不开，换官网的地址，文件一样：[Apple 芯片版](https://downloads.orca.dev/latest/orca-macos-arm64.dmg) · [Intel 芯片版](https://downloads.orca.dev/latest/orca-macos-x64.dmg) · [Windows 版](https://downloads.orca.dev/latest/orca-windows-setup.exe)。
- [ ] 第一次打开 Orca，选「聊天界面」，默认智能体选 Codex，其他几页点「继续」。接着点「安装 Codex」，装好后点「登录」，在打开的网页里用 ChatGPT 账号登录（Windows 上没看到网页，就点任务栏上变红的浏览器图标）。显示「无法安装 Codex」的话，见[详细步骤](hive/README.md#主力电脑发一句话)。
- [ ] 回到 Orca，点顶部的「Codex Chat」标签，弹出的介绍卡片点 × 关掉。对 Codex 说「你好」，能收到回复。
- [ ] 另一台用平时装软件的那个账号（管理员）登录，浏览器能打开 chatgpt.com。是 Mac 的话，账号要有开机密码，没设过就先到「系统设置 → 用户与群组」设一个。
- [ ] 另一台要是靠代理软件上网，打开那个软件的「TUN」模式（也叫「虚拟网卡」或「增强模式」）。只开「系统代理」的话，网页能打开，工蜂的 Codex 却连不上。

<details>
<summary>弹出「命令行开发者工具」窗口</summary>

全新的 Mac 上，两台都可能弹出这个窗口。这是苹果自带的提示，因为 Orca 要用到里面的工具。点「安装」，要是说需要下载字体就点「跳过」，再点「同意」。它在后台下载安装，不用等，也不影响练习。

</details>

> [!IMPORTANT]
> **只接入自己管理、彼此信任的电脑。** 接入会打开另一台电脑的「远程登录」，主力电脑从此能控制它，AI 在那里读写文件时可能不会每次都问你。[接入后另一台电脑会开放什么](hive/README.md#接入后另一台电脑会开放什么)

### 1. 主力电脑发一句话

在 Orca 里打开刚才那个 Codex 聊天（找不到就点顶部标签栏的「＋」，再点「Codex」新开一个），发这句话：

```text
帮我安装 HiveLAN，接入一台电脑，再带我练习一次：https://github.com/chenccc1001/HiveLAN
```

第一次会先要一把「管理钥匙」。打开 [Tailscale 钥匙页](https://login.tailscale.com/admin/settings/keys)，找到「API access tokens」，点「Generate access token」，其他选项保持默认。复制生成的钥匙，到主力电脑的弹窗里点一下框，粘贴后点「好」（Windows 上是「确定」），别发到聊天里。

接着它会问另一台是 Mac 还是 Windows，照实回答。中途要是请你批准，点允许就行。

弹出邀请窗口后，看你是哪一种：

- **两台都是 Mac，又登录同一个 Apple 账户（Apple ID）：** 先去另一台，按 <kbd>⌘</kbd> + <kbd>空格</kbd> 搜「终端」并打开。再回来点「复制邀请」，两分钟内过去粘贴。
- **其他情况：** 点「存成文件」，会打开一个文件夹，里面的「工蜂 a 的邀请」就是。用 U 盘，或者你平时传文件的办法，把它拿到另一台电脑，打开，按 <kbd>Ctrl</kbd> + <kbd>A</kbd>、<kbd>Ctrl</kbd> + <kbd>C</kbd>（Mac 是 <kbd>⌘</kbd> + <kbd>A</kbd>、<kbd>⌘</kbd> + <kbd>C</kbd>）复制整条。

邀请一小时内有效、只能用一次，只给你自己的另一台电脑用，别发到群里或公开的地方。

**看到邀请窗口就对了。**

### 2. 另一台粘贴一行

**另一台是 Mac：** 按 <kbd>⌘</kbd> + <kbd>空格</kbd>，搜「终端」并打开。按 <kbd>⌘</kbd> + <kbd>V</kbd> 粘贴邀请（会占好几行，正常），弹出「已阻止粘贴」就点「仍然粘贴」，再按 <kbd>回车</kbd>。按提示输入这台 Mac 的开机密码，屏幕上什么都不显示，也正常，输完按 <kbd>回车</kbd>。

**另一台是 Windows：** 点「开始」，搜 `PowerShell`，打开「Windows PowerShell」。按 <kbd>Ctrl</kbd> + <kbd>V</kbd> 粘贴邀请（会占好几行，正常），再按 <kbd>回车</kbd>。问「你要允许此应用对你的设备进行更改吗？」时点「是」，别直接按回车，默认是「否」。会多开一个窗口，下载约 250 MB，网慢时要十几分钟，两个都别关。

**显示「准备好了」（英文是 Ready）就对了，回主力电脑看进度。**

<details>
<summary>粘贴不出来</summary>

两台 Mac 登录同一个 Apple 账户，多半是超过了两分钟。回主力电脑对 Codex 说「再发一次邀请」，窗口会再弹出来。还是不行，这次就点「存成文件」，把文件拿过去，打开，全选、复制，再粘贴。

</details>

遇到别的提示，见[详细步骤](hive/README.md#另一台粘贴一行)。

### 3. 看第一次派活

回到主力电脑，等几分钟。一般会先后弹出两个窗口：先是「登录工蜂 Codex」，再是右上角的小窗口，请你在 Orca 里点一下「连接」。照窗口里写的做就行，细说见下面的折叠。要是 Codex 说「我先暂停等候」，就等另一台显示「准备好了」，再对它说「继续」。

接着 Codex 会打开新对话「main-蜂王」（电脑是英文界面的，就叫 main-queen），自动派一次练习：工蜂只看一眼练习文件夹，报回里面的文件名。

**看到「第一次派活成功」就对了。**

<details>
<summary>主力电脑弹出「登录工蜂 Codex」</summary>

另一台还没登录 Codex 时才会出现。

1. 点「打开登录网页」，在网页里登录你自己的 ChatGPT 账号，照提示确认。
2. 网页写着「Signed in to Codex」（已登录 Codex），就可以关掉它。Codex 会接着往下做。关早了，就对 Codex 说「继续登录」。

</details>

<details>
<summary>右上角的小窗口请你点「连接」</summary>

这是最后一下，让 Orca 认识刚接好的那台电脑。

1. 点 Orca 左下角的齿轮，弹出菜单就再点「设置」。
2. 点左边的「远程主机」。
3. 往下找到「hive-a」那一行，把鼠标移上去，右边才会出现「连接」，点它。

小窗口自己关掉后，点左上角的「返回应用」回到聊天，听 Codex 说连上没有。剩下的它会接着做。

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

在「main-蜂王」里这样说就行（第一台工蜂叫 a，第二台叫 b。不点名也行，蜂王会自己安排）：

- 「让工蜂 a 跑一遍项目的测试，只告诉我哪些没通过。」<br>→ 测试在工蜂 a 那台电脑上跑。蜂王只把没通过的项目转告你。

- 「请工蜂 a 分两路检查我桌面上的说明书：一路找错别字，一路找读不懂的地方。」<br>→ 蜂王先送一份过去，两路同时看，再把两份意见合在一起给你。

- 刚接好先试这句：「请工蜂 a 分两路同时做：一路告诉我练习文件夹叫什么，一路数数里面有几个文件。」<br>→ 工蜂 a 上同时开两个 Codex，各做一件。蜂王核对两份结果，再一起告诉你。

也可以指定模型和思考强度，比如「请工蜂 a 用〈模型名〉，思考强度高一点」。想再加一台，就说「再接入一台电脑」。

**两台电脑的文件不会自动同步。** 文件在主力电脑上，就告诉蜂王放在哪，它会送一份给工蜂，做好的再取回主力电脑的桌面。文件本来就在工蜂那台上的话，是 Mac 就别放在「桌面」「文稿」「下载」里，工蜂可能看不到。在「访达」菜单「前往 → 个人」里新建一个文件夹来放，最稳。跑测试要用的工具，得先在工蜂那台装好。

**另一台电脑睡着了就派不了活。** 所以加入时会把它设成插着电就不自己睡着，屏幕照样会关。笔记本请一直插着电，别合盖子。

<br>

## 原理

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/how-it-works-mobile-dark.svg?v=1" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/how-it-works-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/how-it-works-mobile.svg?v=1" />
    <img src="docs/assets/how-it-works.svg?v=1" width="100%" alt="Orca 派活，Tailscale 铺路，SSH 开门，Codex 干活。主力电脑 Orca 窗口里的一句话，沿路越过路由器，走进钥匙打开的门，交给另一台电脑里的工蜂，结果再沿原路回来。" />
  </picture>
</p>

HiveLAN 把四样现成的工具接在一起，各管一件事：

- **Tailscale 铺路。** 它让两台电脑隔着路由器也能互相找到，路上传的东西都是加密的。
- **SSH 开门。** SSH 就是远程登录。主力电脑拿着自己的钥匙进到另一台，把 Codex 和派活要用的部件装好。HiveLAN 只让主力电脑进另一台，反过来不行。
- **Orca 派活。** 它是你说话的窗口。活从这里派出去，结果也回到这里。
- **Codex 干活。** 它是真正动手的 AI，两台电脑上各有一个：主力电脑上的听你说、核对结果，另一台上的动手做。

想看得更细，见[设计说明](docs/00-设计-v3.md)。

<br>

## 常见问题

<details>
<summary><b>需要多份订阅吗？</b></summary>

不需要。HiveLAN 免费开源。工蜂干活会用到它那台电脑上登录的 Codex 账号额度。几台电脑用同一账号，就共用这份额度。

</details>

<details>
<summary><b>卡住了怎么办？</b></summary>

回主力电脑，告诉 Codex 在哪台电脑、哪一步停住了。比如「我在另一台电脑，是 Windows，粘贴以后卡在下载。」还是不行，就[填一张表告诉我们](https://github.com/chenccc1001/HiveLAN/issues/new?template=stuck.yml)，要先登录 GitHub。表格谁都能看到，先遮住密码、钥匙、邀请、验证码和个人信息。

</details>

<details>
<summary><b>找不到「main-蜂王」了怎么办？</b></summary>

标签关掉了也没关系。Orca 左边的「项目」里找两行同名的「蜂群练习」或「Hive-practice」，点下面那一行，会打开一个新的 Codex 聊天。直接说想让工蜂做什么，它会接着派活。以前派出去的，问它「做到哪了」就行。

</details>

<details>
<summary><b>怎么更新？</b></summary>

让工蜂那几台开着、连上网，在主力电脑上对 Codex 说「帮我更新 HiveLAN 和已接好的工蜂：<https://github.com/chenccc1001/HiveLAN>」。已接好的不用重新接。换主力电脑和卸载，见[详细步骤](hive/README.md#更新换电脑和卸载)。

</details>

<details>
<summary><b>怎么移除一台电脑？</b></summary>

等任务结束后，对 Codex 说「请移除工蜂 a」，把 a 换成实际名称。项目文件会保留。「远程登录」不会自动关，那台电脑的 Codex 登录会留着，Tailscale 里的设备记录也要自己删，见[详细步骤](hive/README.md#接入后另一台电脑会开放什么)。

</details>

<br>

> 给 AI 助手：请先读 [hive/SKILL.md](hive/SKILL.md)，按它的步骤从安装一直做到打开练习窗口。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/footer-dark.svg?v=1" />
    <img src="docs/assets/footer-light.svg?v=1" width="100%" alt="" />
  </picture>
</p>

<p align="center"><a href="#开始">回到开始</a> · <a href="hive/README.md">详细步骤</a> · <a href="docs/00-设计-v3.md">设计说明</a> · <a href="https://github.com/chenccc1001/HiveLAN/issues/new?template=stuck.yml">反馈问题</a></p>

<p align="center"><sub>HiveLAN 是独立开源项目，与所提产品无官方关联。图标归各自权利人所有。以 <a href="LICENSE">MIT 许可</a>发布。</sub></p>
