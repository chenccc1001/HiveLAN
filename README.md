# HiveLAN 🐝

**让你平常用的 Claude Code / Codex，把活派到你自己的另一台电脑上干。**

每台电脑装一个 HiveLAN、登录同一个账号，就连好了。不用懂网络，不用配 SSH，不用开端口。

```
你（在主力电脑上）：  "这个测试太慢了，放到旧电脑上跑，我要剪视频。"
Claude Code：         → 发现旧电脑空闲、装着 Codex → 派过去 → 等它做完 → "旧电脑跑完了，全部通过。"
```

> 状态：**早期内测版（macOS）**。已在两台 Mac 上实测：互相发现、双向派活、Claude Code 与 Codex 自动派活和取回结果、独立评审。

---

## 它能帮你做什么

- **把重活挪走**：编译、跑测试、长时间任务放到旧电脑，主力电脑不卡。
- **同时干好几件事**：几台电脑各开一个 agent，各干各的。
- **请另一个 AI 独立把关**：把原始问题交给另一台电脑上的 Codex / Claude 独立判断（只读，不告诉它你的看法），再对比两边结论。

## 怎么用（两台 Mac）

**1. 每台电脑都装上并登录**（第一次会自动下载编译工具，要几分钟；正式版会提供双击安装包）：

```sh
git clone <本仓库地址> && cd HiveLAN && bash scripts/install.sh
```

浏览器会打开 HiveLAN 页面，点「去登录」，用谷歌 / 微软 / 苹果 / GitHub 账号登录。**每台电脑登录同一个账号**，它们就会自动出现在彼此的页面上。

> 登录页面由 [Tailscale](https://tailscale.com) 提供，它负责让你的电脑安全地互相连上（端到端加密，不经过 HiveLAN 的服务器——HiveLAN 也没有服务器）。HiveLAN 不会接管你的上网流量。

**2. 点一次「允许」**：两台都装好后，页面上会弹出"发现你的另一台电脑"，点「允许」。只有你允许过的电脑能用这台电脑，随时可以撤销。

**3. 直接用**：重新打开 Claude Code / Codex（安装时已经自动教会它们派活），说"把这个放到别的电脑上做"就行。也可以在 HiveLAN 页面上手动派活。

遇到问题运行 `hivelan doctor`，它会告诉你卡在哪一步、该怎么办。

## 你需要知道的

| | |
|---|---|
| **谁能用我的电脑** | 只有登录同一个账号、并且你点过「允许」的电脑。随时可以撤销，也可以暂停接活 |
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

HiveLAN lets the coding agent you already use (Claude Code, Codex) hand work to your *other* computers. Install HiveLAN on each Mac and sign in with the same account (networking is an embedded Tailscale node, so there is nothing else to install or configure). Click "Allow" once when the other computer shows up (installation also teaches Claude Code and Codex to dispatch), then just ask your agent to "run this on the other computer". It also supports an independent-review mode, where a second agent on another machine judges the original question without seeing your agent's conclusion. Early preview, macOS only; docs are in Chinese for now.
