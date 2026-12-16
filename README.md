# HiveLAN 🐝

**让你平常用的 Claude Code / Codex，把活派到你自己的另一台电脑上干。**

每台电脑装一个 HiveLAN、登录同一个账号，就连好了。不用懂网络，不用配 SSH，不用开端口。

```
你（在主力电脑上）：  "这个测试太慢了，放到旧电脑上跑，我要剪视频。"
Claude Code：         → 发现旧电脑空闲、装着 Codex → 派过去 → 等它做完 → "旧电脑跑完了，全部通过。"
```

> 状态：**早期内测版（macOS）**。已在两台 Mac 上实测：Codex 照着说明书自己安装并配对、四步引导全部自动打勾、派活和取回结果、独立评审。

---

## 它能帮你做什么

- **把重活挪走**：编译、跑测试、长时间任务放到旧电脑，主力电脑不卡。
- **同时干好几件事**：几台电脑各开一个 agent，各干各的。
- **请另一个 AI 独立把关**：把原始问题交给另一台电脑上的 Codex / Claude 独立判断（只读，不告诉它你的看法），再对比两边结论。

## 怎么用：不用装软件，跟你的 AI 说一句话

**1. 在你平常用的电脑（指挥电脑）上**，对 Codex 或 Claude Code 说：

> 帮我安装 HiveLAN：<本仓库地址>

它会照着仓库里的 [`SKILL.md`](SKILL.md) 装好，并打开 HiveLAN 网页。网页上先登录一个账号（谷歌 / 微软 / 苹果 / GitHub 都行）。

**2. 在网页上点 ✓「让第一台电脑替你跑 agent 吗？」**，跟着 4 步走，每一步都写着在哪做、为了什么，做完自动打勾：

| 步 | 在哪做 | 做什么 |
|---|---|---|
| 1 | 那台电脑 | 把网页给的一句话（带配对码）发给那台电脑的 AI，它自己装好 |
| 2 | 这台 | 点「打开授权页」让它加入你的网络（同一个 Wi-Fi 会自动发现） |
| 3 | 这台 | 它上面的 AI 多半已经登录，自动通过 |
| 4 | 自动 | 派一个小活试跑，拿回结果就打勾 |

**3. 直接用**：以后对你的 Codex / Claude 说"把这个放到帮手电脑上做"就行。想再加一台，网页上点「再叫一台电脑来帮忙」。

> 网络由 [Tailscale](https://tailscale.com) 提供（端到端加密直连，不经过 HiveLAN 的服务器——HiveLAN 也没有服务器），HiveLAN 不会接管你的上网流量。

**谁指挥谁**：第一台是**指挥电脑**，只往外派活、不接活；后加的都是**帮手电脑**，接指挥电脑的活，帮手之间互通。手机可以用 Orca 当指挥（网页「手机」页有 3 步说明）。

遇到问题运行 `hivelan doctor`，它会告诉你卡在哪一步、该怎么办。

## 你需要知道的

| | |
|---|---|
| **谁能用我的电脑** | 只有登录同一个账号、并且用你的配对码配对过的电脑；指挥电脑不接活。随时可以暂停接活 |
| **在哪里干活** | 默认在 `~/HiveLAN/jobs/` 下新建的空文件夹里；你登记过的项目文件夹；或者从 git 仓库克隆指定版本。不会主动去别的文件夹；agent 实际能碰到什么，还取决于这台电脑上 Codex / Claude 自己的权限设置 |
| **用谁的额度** | 用**接活那台电脑**上登录的 Codex / Claude 账号 |
| **代码怎么过去** | 现在不会自动同步你还没提交的改动。要在别的电脑上测某个版本，先提交并推到仓库 |
| **代理软件** | 开着 Clash / FlClash 等代理也能用：HiveLAN 会自动识别并兼容 |
| **怎么停** | `hivelan down` 停止并取消开机自启 |

## 文档

| 文件 | 内容 |
|---|---|
| [docs/00-设计-v2.md](docs/00-设计-v2.md) | 设计：为什么这样做、架构、安全原则 |
| [hivelan/](hivelan/) | 程序源码（Go） |
| [docs/07-手动搭建方案（旧版README）.md](docs/07-手动搭建方案（旧版README）.md) | 进阶：用 Tailscale + SSH + Orca 手动搭建（第一版方案），以及 [01～06](docs/) 的详细教程 |
| [plugins/ssh-file-viewer/](plugins/ssh-file-viewer/) | Orca 插件：只读浏览服务器上的文件 |

## 和其他项目的关系

HiveLAN 用 [Tailscale](https://github.com/tailscale/tailscale) 的开源库（tsnet）连网，用你电脑上已有的 Claude Code / Codex 干活。它不是这些产品的官方项目；名称归各自所有者。已经熟悉 [Orca](https://github.com/stablyai/orca) 的用户，可以看 docs/07 的手动方案。

姊妹项目 **MonkeyAK**（实验）：让很多陌生人自愿贡献电脑一起做一个项目，agent 关在沙盒里领活。HiveLAN 只管你自己的电脑。

## License

[MIT](LICENSE)

---

## English summary

HiveLAN lets the coding agent you already use (Claude Code, Codex) hand work to your *other* computers. It ships as an agent skill: give the repo URL to your agent and it installs everything from `SKILL.md`. A local web page then walks you through adding each helper computer in four auto-checked steps (a one-time pairing code, one click to join the network, agent login, a test job). The first computer commands; helpers run the work and can reach each other. Networking is an embedded Tailscale node, so there is nothing else to install. Early preview, macOS only; docs are in Chinese for now.
