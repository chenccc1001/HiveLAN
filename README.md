<p align="center">
  <img src="docs/assets/hivelan-banner.svg" alt="HiveLAN：蜂王指挥，工蜂一起干活" width="100%" />
</p>

<h3 align="center">让你的 Codex / Claude Code / Antigravity，把活派到另一台电脑上干。</h3>

<p align="center">
  家里的旧 MacBook、书房的 iMac、办公室的 Mac mini——<b>闲着也是闲着，让它们替你的 AI 干活。</b><br/>
  不用懂网络，不用配 SSH，不用开端口。<b>对你的 AI 说一句话就装好</b>，加一台电脑最快 4 步，1 步手动设置，1 步负责授权，剩下全自动。
</p>

<p align="center">
  <a href="./README.md">简体中文</a>&nbsp;·&nbsp;<a href="./README_EN.md">English</a>
</p>

<p align="center">
  <img alt="status" src="https://img.shields.io/badge/状态-早期预览-eda94a?style=flat-square" />
  <img alt="platform" src="https://img.shields.io/badge/平台-macOS-5b5bd6?style=flat-square&logo=apple&logoColor=white" />
  <img alt="agents" src="https://img.shields.io/badge/适用于-Claude%20Code%20%7C%20Codex%20%7C%20Antigravity-1d1f2b?style=flat-square" />
  <img alt="install" src="https://img.shields.io/badge/安装方式-Agent%20Skill-1fa971?style=flat-square" />
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-MIT-8b8bf0?style=flat-square" /></a>
</p>

<p align="center">
  <b><a href="#start">马上开始</a></b>&nbsp;·&nbsp;<b><a href="#add">加一台电脑</a></b>&nbsp;·&nbsp;<b><a href="#use">怎么用</a></b>&nbsp;·&nbsp;<b><a href="#safety">安全吗</a></b>&nbsp;·&nbsp;<b><a href="#faq">常见问题</a></b>
</p>

> **内测中：HiveLAN v3「连接蜂巢」**——新版在 [`hive/`](hive/README.md)，安装和用法看 [hive/README.md](hive/README.md)。本页下面是旧版说明，待更新。

<p align="center"><img src="docs/assets/connect-hive-animated.svg" alt="连接蜂巢：散落的电脑拼成一个蜂巢" width="100%" /></p>

---

## 一句话，让另一台电脑替你干活

```text
你（在主力电脑上）：这个测试太慢了，放到旧电脑上跑，我要剪视频。
Claude Code：      → 发现旧 MacBook 空闲、装着 Codex → 派过去 → 等它做完
                   "旧电脑跑完了，128 个测试全部通过。"
```

<table>
  <tr>
    <td width="33%" valign="top">
      <h4>🏋️ 把重活挪走</h4>
      编译、跑测试、长时间任务丢给闲着的电脑，主力电脑不卡，你接着干自己的事。
    </td>
    <td width="33%" valign="top">
      <h4>🐝 几台一起干</h4>
      按干活时登录的 <b>AI 账号</b>计费和使用额度。多台电脑登录同一个账号，就共用这份额度，加电脑不会增加额度。
    </td>
    <td width="33%" valign="top">
      <h4>🧐 请另一个 AI 独立把关</h4>
      把原始问题交给另一台电脑上的 AI <b>只读</b>审一遍（Codex、Claude 只读；实验支持的 Antigravity 尽量限制、不保证只读），不告诉它你的看法，再对比两边结论。
    </td>
  </tr>
</table>

<a id="start"></a>

## 🚀 马上开始

**你需要：** 两台以上的 Mac（目前只支持 macOS）；平时用的那台上装着 Codex、Claude Code 或 Antigravity（实验支持，命令行 `agy`，完整后台流程尚未实测）；帮手电脑上也装一个并登录（第 3 步可以在你这台上替它授权 Codex）。

**不用下载安装包。** 在你平常用的电脑上，把下面这句话原样发给 Codex、Claude Code 或 Antigravity：

```text
帮我安装 HiveLAN：https://github.com/chenccc1001/HiveLAN
```

它会读仓库里的 [`SKILL.md`](SKILL.md)，自己下载、编译、安装，然后打开 HiveLAN 的网页。网页上登录一个**联网账号**（谷歌 / 微软 / 苹果 / GitHub 都行，只用来让你的电脑们互相找到，和 AI 的账号无关）——这台就是你的**指挥电脑**了：你在这台上看网页、对这台的 AI 说话，活由它分给帮手。

> 第一次安装要编译几分钟。安装前会先备份；换上新程序后哪一步失败，会尝试停掉新的、把原来的程序和设置放回去，并告诉你恢复结果（备份留在 `~/.hivelan/install-backup-…`）。
>
> **注意：** 派到别的电脑的活，拿不到你本地**还没提交**的代码。要在别的电脑上跑某个版本，先提交并推送（见[常见问题](#faq)）。

<a id="add"></a>

## ➕ 加一台电脑：4 步，每一步都告诉你"在哪做、为了什么"

在网页上点「添加第一台帮手电脑」，跟着走就行。网页只展开**当前这一步**，上方显示已完成几步。

<p align="center">
  <img src="docs/assets/screen-adding.png" alt="加一台电脑：左边是蜂巢和电脑占用，右边是当前步骤" width="100%" />
</p>

| 步 | 在哪做 | 做什么 | 为了什么 |
|:--:|:--:|---|---|
| **1** | 那台电脑 | 网页给你一句话（含一次性邀请），复制给**那台电脑**的 AI，它自己装好 | 让它能接你派的活。一般只有这一步要去那台电脑（不在同一个 Wi-Fi、或 Claude 没登录时还要再去一次） |
| **2** | 这台 | 点「在这台电脑上打开授权页」，用同一个联网账号登录 | 两台电脑安全地找到对方（同一个 Wi-Fi 会自动发现） |
| **3** | 这台 | 那台的 AI 多半已经登录，自动打勾。Codex 没登录的，在这台上就能替它授权；Claude、Antigravity 要在那台电脑上登录一次 | 按帮手上登录的 AI 账号计费，同一账号共用额度 |
| **4** | 通常自动 | 派一个小活试跑（算 2 的 100 次方），核对答案对了才打勾 🎉 | 亲眼确认一切都通了 |

两台在同一个 Wi-Fi、帮手已登录 Codex 或 Claude 时最快；其他情况网页会告诉你还需要做什么。只装 Antigravity 时，需要在网页手动点一次试跑，以后派活也要明确说用 Antigravity。

再加一台，点「再叫一台电脑来帮忙」，还是这 4 步。每格是一台电脑，顶角戴王冠的是指挥电脑，旁边是帮手。每只工蜂代表一个 AI，扇翅表示正在干活，蜂蜜越高表示电脑越忙。「电脑占用」列出每台电脑能用的 AI，点「详细」可看 CPU 负载和内存。

<a id="use"></a>

## 💬 加完之后：不用再打开网页

<p align="center">
  <img src="docs/assets/screen-done.png" alt="手机上的蜂巢：一只工蜂在干活，另一只闲着" width="390" />
</p>

以后直接对你的 Codex / Claude / Antigravity 说话就行，比如：

```text
把这个活放到帮手电脑上做
让书房那台跑一下完整测试，跑完告诉我结果
请另一台电脑的 Claude 独立检查一下这个方案，不要看我的结论
```

你的 AI 会自己挑最闲的那台、写好完整的任务说明派过去、等结果回来再告诉你。

> 每个活默认最长跑 60 分钟。结果（最后的回答）会传回来；活里改动的文件留在那台电脑上（在 git 仓库里干的活，详情里能看到改了哪些文件）。

> 想用手机指挥、或者把"看的屏幕"和"指挥的 AI"放在不同电脑上？见 [进阶：极致轻量的用法](docs/08-进阶-极致轻量.md)。第一次用不需要。

## 🧭 谁指挥谁

```mermaid
flowchart TB
    you(("你")) -- 说一句话 --> main["🖥️ 指挥电脑<br/><sub>只派活，不接活</sub>"]
    main -- 派活 --> a["💻 帮手 A<br/><sub>Codex</sub>"]
    main -- 派活 --> b["💻 帮手 B<br/><sub>Codex · Claude</sub>"]
    main -- 派活 --> c["💻 Mac mini<br/><sub>Claude</sub>"]
```

- 第一台是**指挥电脑**，就是你平时用的那台：网页和你的 AI 都在这里。它只往外派活，**永远不接别人的活**，不会被别人占用。
- 后加的都是**帮手**：只接指挥电脑的活。
- 帮手名单只由指挥电脑管：在网页上点「移除」，指挥电脑就不再往它派**新的**活，在线的帮手会收到通知解除配对，不在线的等它上线时再通知。已经在跑的活不会自动停：**想让它停，先在「最近的活」里点取消，再移除**。
- 高级设置里可以打开「帮手之间互相派活」（默认关）。只在你把指挥用的 AI 放在帮手电脑上时才需要。

<a id="safety"></a>

## 🔒 安全吗？

| | |
|---|---|
| **谁能用我的电脑** | 只有你的联网账号下、并且用**一次性邀请**配对过的电脑。邀请 30 分钟过期、只能配一台；配对时双方用邀请里的密钥互相校验，密钥本身不在电脑之间传。**你复制的那句话里就含着这个密钥**：只发给要加的那台电脑的 AI，别贴到别处 |
| **连接** | 用 [Tailscale](https://github.com/tailscale/tailscale) 的开源库内置在程序里，全程端到端加密；能直连就直连，连不上时走加密中转，中转方看不到内容。HiveLAN 自己**没有服务器**，也不接管你的上网流量 |
| **活在哪里干** | 默认在 `~/HiveLAN/jobs/` 下新建的空文件夹里；或者你登记过的项目文件夹；或者从 git 仓库克隆指定版本。AI 实际能碰到什么，还取决于那台电脑上这些 AI 自己的权限设置 |
| **不会层层转派** | 通过 HiveLAN 的正常命令和接口，正在干活的 AI 会被禁止继续派活、改配对、改设置，说明书也要求它不安装、不重新配置 HiveLAN。这些是 HiveLAN 自己的限制，**不是系统级隔离**：AI 能碰到什么文件，还是看那台电脑上 AI 自己的权限设置 |
| **用谁的额度** | 按**干活那台电脑**上登录的 AI 账号计费和使用额度，同一账号共用额度 |
| **想停就停** | 帮手网页上点「暂停接活」；或者 `~/.local/bin/hivelan down` 彻底停止并取消开机自启。暂停、移除只挡住新的活，已经在跑的活要在「最近的活」里点取消 |
| **Orca、手机** | 高级设置里的「用 Orca 当操作台」「用手机当遥控器」用的是 **Orca 自己的授权**，和 HiveLAN 无关：手机连上后能操作那台电脑的终端、文件和 AI。只连你自己的设备；手机丢了：在指挥电脑 Orca 的「手机（Mobile）」设置里，从已配对设备里移除它并确认。已经在用 Orca 的，也顺便看看这台电脑还向手机开放了哪些别的电脑。HiveLAN 不需要帮手电脑装 Orca |
| **配对丢了回执** | 网络在配对最后一步断了，指挥电脑会尝试补上——只对已经用密钥证明过自己的那一台 |

<a id="faq"></a>

## ❓ 常见问题

<details>
<summary><b>两台电脑不在同一个 Wi-Fi，能用吗？</b></summary>
<br/>
能。同一个 Wi-Fi 时，指挥电脑会自动发现新电脑；不在一起时，网页等一会儿会提示你：在那台电脑上运行 <code>~/.local/bin/hivelan status</code>，把显示的登录链接拿到指挥电脑的浏览器里打开，用同一个联网账号登录。之后两台在哪都能互相找到。
</details>

<details>
<summary><b>我开着 Clash / FlClash 这类代理软件，有影响吗？</b></summary>
<br/>
一般没影响，HiveLAN 会自动识别并兼容。如果一直连不上，运行 <code>~/.local/bin/hivelan doctor</code>，它会告诉你卡在哪、该怎么办（常见是关掉代理软件的「虚拟网卡 / 增强模式」）。
</details>

<details>
<summary><b>我本地还没提交的代码，能带到另一台电脑上吗？</b></summary>
<br/>
现在不会自动同步。要在别的电脑上跑某个版本，先提交并推送到仓库，你的 AI 会用「仓库地址 + 版本号」派活，那台电脑会克隆出完全相同的代码。
</details>

<details>
<summary><b>派出去的活网络断了，会不会两台电脑各干一遍？</b></summary>
<br/>
新活由后台自动编号，派活凭证长期保留。断网后用原编号和原参数重试，系统只认原来的电脑。查不到凭证时，请先核对「最近的活」，别换编号重派。如果本机所有记录一起恢复到过去，HiveLAN 无法识别这次回退。
</details>

<details>
<summary><b>Antigravity 在那台电脑上明明登录了，HiveLAN 却说没登录？</b></summary>
<br/>
Antigravity 目前是实验支持。如果之前通过远程连接（SSH）登录 <code>agy</code>，HiveLAN 后台可能读不到登录信息。建议在那台电脑<b>自己的</b>「终端」里运行 <code>agy</code> 登录一次，再到网页点「重新检测」。如果仍显示没登录，先用 Codex 或 Claude。
</details>

<details>
<summary><b>支持 Windows / Linux 吗？</b></summary>
<br/>
目前只支持 macOS。Windows 版正在计划中，Linux 在路线图上。
</details>

<details>
<summary><b>出问题了怎么办？</b></summary>
<br/>
运行 <code>~/.local/bin/hivelan doctor</code>，或者直接对你的 AI 说「HiveLAN 好像不对，帮我看看」——它会照 <code>SKILL.md</code> 去检查。
</details>

<details>
<summary><b>⌨️ 命令速查（一般不用自己敲，你的 AI 会用）</b></summary>
<br/>

| 命令 | 作用 |
|---|---|
| `~/.local/bin/hivelan open` | 打开网页 |
| `~/.local/bin/hivelan status` | 看看有哪些电脑、忙不忙（`-json` 给 AI 读） |
| `~/.local/bin/hivelan dispatch -stdin` | 新活自动编号，重试才填 `-request-id <原编号>`（`-computer` 指定电脑、`-review` 独立评审、`-json` 给 AI 读） |
| `~/.local/bin/hivelan job -wait 30 <电脑编号> <活的编号>` | 看活的结果 |
| `~/.local/bin/hivelan unpair` | 这台帮手退出 |
| `~/.local/bin/hivelan doctor` | 自动检查 |
| `~/.local/bin/hivelan down` | 停止 |
</details>

## 📚 更多

| | |
|---|---|
| [`SKILL.md`](SKILL.md) | 给 AI 看的说明书：怎么安装、怎么派活、哪些事不能做 |
| [docs/00-设计-v2.md](docs/00-设计-v2.md) | 设计：为什么这样做、架构、安全原则、每轮审查的修复记录 |
| [hivelan/](hivelan/) | 程序源码（Go，一个文件就能跑） |
| [docs/08-进阶-极致轻量.md](docs/08-进阶-极致轻量.md) | 进阶：手机指挥、屏幕和指挥 AI 分开放 |
| [docs/07-手动搭建方案（旧版README）.md](docs/07-手动搭建方案（旧版README）.md) | 进阶：用 Tailscale + SSH + Orca 手动搭建 |
| [docs/06-路线图.md](docs/06-路线图.md) | 路线图 |

**和其他项目的关系：** HiveLAN 用 Tailscale 的开源库（tsnet）连网，用你电脑上已有的 Claude Code / Codex / Antigravity 干活。它不是这些产品的官方项目，名称归各自所有者。

> **状态：早期预览（v0.6.4，只支持 macOS）。** 已在两台 Mac 上实测：AI 读说明书自己安装、邀请配对、四步自动打勾、派活取回结果、移除帮手。欢迎提 Issue。

## License

[MIT](LICENSE)

## AI 标志

Codex 使用的 OpenAI 标志、Claude 标志和 Antigravity 标志分别归 OpenAI、Anthropic 和 Google 所有，仅用于标识 HiveLAN 支持的 AI。公开发布前需核对各家的品牌使用规定，必要时将 `hivelan/app.js` 中的 `USE_OFFICIAL_MARKS` 改为 `false`，切回自绘字母标 Cx、Cl、Ag。
