# HiveLAN

**把家里闲置的旧电脑串成一个 agent 集群：主力电脑只当屏幕，手机也能指挥，活分散到每台机器上跑。**

> 状态：早期版本。作者自己用 4 台电脑 + 1 部手机 + 1 台 GPU 服务器实际跑通，文档来自真实搭建记录。
> 欢迎试用和提 issue。English summary at the bottom.

---

## 为什么要做这个

Claude Code、Codex 这类编程 agent，大模型本身在云端跑，但 **agent 干活时在本机跑的东西**（编译、跑测试、开浏览器、起开发服务器、处理数据、生成游戏素材……）全都吃本机的 CPU 和内存。
同时开几个 agent，再加上你自己剪个视频、开一堆网页，再好的电脑也会卡。

HiveLAN 的思路很简单：

- **主力电脑轻量化**：只开 [Orca](https://github.com/stablyai/orca) 的界面看和指挥，不跑重活，甚至可以关机。
- **旧电脑当工人**：每台闲置电脑装一个 Orca 后台，agent 在那里干活，资源互不抢占。
- **任何一台都能当指挥**：机器之间互相配对后，A 机上的 agent 可以把任务派给 B 机上的 agent。
- **手机也能指挥**：手机装 Orca 移动端，出门在外也能看进度、插话。
- **能接本地大模型（规划中）**：有显卡的旧电脑跑本地模型，作为一个工人接进来。
- **计算服务器只算不跑 agent**：数据和重计算放在 GPU 服务器，agent 通过 SSH 下发命令。

## 架构一览

```
                ┌──────────── Tailscale 虚拟局域网（不开端口、不暴露公网） ────────────┐
                │                                                                   │
   📱 手机 Orca ─┼─┐                                                                  │
                │ │   SSH 端口转发 / Orca 配对                                       │
   💻 主力电脑 ──┼─┼──────────────┬───────────────────┬───────────────────┐          │
   (Orca 界面)   │ │              ▼                   ▼                   ▼          │
                │ └──────►  🖥 工人机 A  ◄──隧道──►  🖥 工人机 B         🖥 工人机 C     │
                │          Orca 后台               Orca 后台           Orca 后台      │
                │          Claude Code             Codex 等            本地大模型(规划) │
                └──────────────────┬──────────────────────┬────────────────────────────┘
                                   │ SSH（只执行计算命令）    │
                                   ▼                      ▼
                             🧮 GPU / 计算服务器（数据、计算、git 主仓库；不跑 agent）
```

三层分工，各管一件事：

| 层 | 工具 | 负责 |
|---|---|---|
| 修路 | Tailscale | 让分散在各处、躲在路由器后面的机器能互相连上 |
| 开门 | SSH 钥匙 | 决定谁能登录谁；每台机器自己的钥匙，并限制来源地址 |
| 派活 | Orca | 在 SSH 之上管理每台机器的项目、终端和 agent，跨机器派任务 |

## 和"一台电脑开很多 agent"相比

| | 一台电脑全开 | HiveLAN |
|---|---|---|
| 编译 / 测试 / 浏览器的负载 | 全挤在一台 | 分到各台工人机 |
| 主力电脑 | 经常卡 | 只开界面，可以关机 |
| 旧电脑 | 吃灰 | 变成工人 |
| 某台出问题 | 全部受影响 | 只影响那一台 |
| 不同 agent / 账号的网络出口 | 一样 | 每台各走各的网络（不开出口节点） |

> 说明：模型用量（token）和服务商的速率限制不会因为多几台电脑而消失；HiveLAN 解决的是 **本机执行的负载** 和 **多机管理** 问题。

## 快速开始

需要：至少两台电脑（macOS 已实测；Linux / Windows 部分实测），一个 Tailscale 账号（免费版够用），Orca。

1. 每台机器装 Tailscale，加入同一个网络，并在后台关掉授权到期 → [docs/02-搭建步骤.md#1](docs/02-搭建步骤.md)
2. 给每对"发起方 → 被登录方"配 SSH 钥匙，加上 `from=` 来源限制 → [第 2 步](docs/02-搭建步骤.md)
3. 主力电脑装 Orca 桌面版，用 SSH 连接把 Orca 后台部署到每台工人机 → [第 3 步](docs/02-搭建步骤.md)
4. 工人机之间建常驻隧道并配对，实现互相派活 → [第 4 步](docs/02-搭建步骤.md)、[scripts/install-orca-link.sh](scripts/install-orca-link.sh)
5. 手机装 Orca，配对各台机器 → [第 5 步](docs/02-搭建步骤.md)
6. 建一个"指挥中枢"项目，放一份写明机器分工的 `CLAUDE.md` → [templates/](templates/)

然后在指挥中枢里对 agent 说一句"派一个 Codex 工人到 B 机上做 xxx"就行了。

## 愿景：访客工人模式（规划中）

> 想象一个主播开播做游戏。每天，观众们把自己的闲置电脑和 agent 接进来，**随时随地都能加入**他的项目：
> 有人的 agent 认领一个关卡，有人的做角色，有人的做音效。几千台电脑同时在干活，屏幕上上万个 agent 的终端在滚动，
> 弹幕刷着"我的电脑在做第三关！"。几小时后，大家一起交出一个能玩的游戏。

现在的 HiveLAN 只用来串联**你自己的电脑**。第二阶段的**访客工人模式**想更进一步：**把成千上万台电脑、上万个 agent 的火力集中起来，交到项目发起人手里**；怎么组织这些火力（拆任务、审核、合并），留给发起人和后来者去发挥。

- 访客电脑**主动去任务服务器领活**，不开任何端口；
- agent 在**一次性沙盒**里干活，碰不到访客的文件和账号，干完即销毁；
- 访客也碰不到发起人的电脑，交回的结果由发起人决定用不用；
- 默认用 DeepSeek 这类**开源模型**（API 或本地显卡）；商业 AI 订阅需发起人先和各家沟通。

这是**抛砖引玉**：完整设计见 [docs/06-路线图.md](docs/06-路线图.md#第二阶段访客工人模式抛砖引玉尚未实现)，还没实现，非常欢迎技术爱好者一起来挑毛病、改设计、认领一块来做。

## 文档

| 文件 | 内容 |
|---|---|
| [docs/01-原理.md](docs/01-原理.md) | 三层分工、数据怎么走、常见疑问 |
| [docs/02-搭建步骤.md](docs/02-搭建步骤.md) | 从零搭起来的完整步骤 |
| [docs/03-派活与指挥.md](docs/03-派活与指挥.md) | 跨机器派活的命令、指挥中枢的用法 |
| [docs/04-排障.md](docs/04-排障.md) | 真实踩过的坑：MTU、来源地址、隧道半断、钥匙串…… |
| [docs/05-安全.md](docs/05-安全.md) | 推荐的安全规则 |
| [docs/06-路线图.md](docs/06-路线图.md) | 本地大模型、自动化安装、更多机器；第二阶段：访客工人模式 |
| [templates/](templates/) | 给指挥 agent 和工人 agent 的规矩模板 |
| [scripts/](scripts/) | 常驻隧道、MTU 修复的安装脚本 |
| [plugins/ssh-file-viewer/](plugins/ssh-file-viewer/) | Orca 插件：在侧边栏只读浏览服务器上的文件、表格、PDF、图片 |

## 和 Orca 的关系

HiveLAN 不是 Orca 的分支，也不是官方项目；它是一套**基于 Orca + Tailscale + SSH 的搭建方案、脚本和插件**。Orca、Tailscale、Claude、Codex 等名称归各自所有者。

## License

[MIT](LICENSE)。插件里打包的第三方库保留各自许可（pdf.js：Apache-2.0；highlight.js：BSD-3-Clause）。

---

## English summary

HiveLAN turns spare computers into an agent cluster. Your main laptop runs only the [Orca](https://github.com/stablyai/orca) UI (or is switched off); every spare machine runs an Orca backend and does the actual work (builds, tests, browsers, data). Machines are joined by a Tailscale tailnet, authenticated with per-machine SSH keys restricted by source address, and paired so that an agent on one machine can dispatch work to an agent on another. A phone running Orca can supervise everything. A GPU server holds data and runs compute commands but never runs agents. Planned next: a **guest worker mode**, where anyone can volunteer a spare machine and their own agent to a public project (say, a streamer building a game live with their audience) - guests pull tasks from a coordinator without opening any port, agents run in throwaway sandboxes with open models, and the project owner decides what to do with the results. HiveLAN gathers the firepower; organizing it is left to the owner and to whoever wants to build on top. Docs are currently in Chinese; English translation is on the roadmap.
