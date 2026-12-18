<p align="center">
  <img src="docs/assets/hive-story.svg?v=4" alt="一台电脑指挥，几台电脑一起干活：连接蜂巢、填入工蜂、派发任务、蜂王登基" width="100%" />
</p>

<h1 align="center">HiveLAN</h1>

<h3 align="center">一台电脑指挥，几台电脑一起干活</h3>

<p align="center">
  你只在主力电脑上说话，AI 把重活分到你的其他 Mac 上去做。
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><img alt="内测" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=%E5%86%85%E6%B5%8B&color=eda94a&style=flat-square" /></a>
  <img alt="macOS" src="https://img.shields.io/badge/macOS-1d2233?style=flat-square&logo=apple&logoColor=white" />
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/许可-MIT-1d2233?style=flat-square" /></a>
</p>

<p align="center"><a href="README_EN.md">English</a></p>

<br/>

**适合你，如果你：**

- **有好几台电脑、好几个 AI 订阅**：想在一个窗口里同时指挥它们，几件事一起推进。
- **有一台闲着的旧 Mac**：接进来就是随叫随到的帮手，跑测试、编译、长任务都交给它。
- **心疼主力电脑**：风扇狂转、磁盘反复读写的活都挪走，主力电脑保持安静、不卡。

**蜂王**＝你的主力电脑，只负责听你说话、分配任务。<br/>
**工蜂**＝你的其他电脑，真正干活的地方。

## 开始

**准备：** 两台 Mac。主力电脑上装好并登录 [Tailscale](https://tailscale.com/download)，装好 [Orca](https://github.com/stablyai/orca)（拖进“应用程序”再打开）。

**1. 在主力电脑上**，打开 Orca，在 Codex 对话里发这一句：

```text
帮我安装 HiveLAN，接入一台电脑，再带我练习一次：https://github.com/chenccc1001/HiveLAN
```

**2. 在另一台电脑上**，打开“终端”，粘贴 AI 给你的那一行，按提示输入这台电脑的开机密码。

**3. 回到主力电脑**，剩下的 AI 自己做完。最后 Orca 会打开「main-蜂王」窗口，带你派出第一个任务。

> 第一次会请你做几件小事：在 Tailscale 网页生成一串钥匙，粘进弹窗；在 ChatGPT 网页打开一个开关；在另一台电脑输一次开机密码；在网页输一次验证码。每一步 AI 都会告诉你点哪里。

> 给 AI 助手：请先读 [hive/SKILL.md](hive/SKILL.md)，按它的步骤从安装一直做到打开练习窗口。

想再加一台，就说“再接入一台电脑”。

## 以后怎么用

都在「main-蜂王」窗口里，像跟同事说话一样：

```text
让工蜂 a 把这个项目的测试全跑一遍，把失败的列出来。
在工蜂 a 开 3 个子 agent，各审查一个文件，最后汇总给我。
我要剪视频，剩下的活都交给工蜂。
```

还可以直接说用哪个模型、思考强度多高。

## 常见问题

<details>
<summary><b>安全吗？</b></summary>

- 蜂王能完全控制工蜂，工蜂进不了蜂王。
- 工蜂上的 AI 不会逐条请你批准，能读写那台电脑上的文件。**只接入你自己的电脑，或你完全信任的人的电脑。**
- 还没做完的安全事项都公开在 [安全待办](docs/03-安全待办.md)。

</details>

<details>
<summary><b>要花钱吗？</b></summary>

HiveLAN 免费开源。AI 的用量按每台电脑登录的账号算：几台电脑登录同一个账号，就共用这个账号的额度。

</details>

<details>
<summary><b>工蜂上跑的是哪个 AI？</b></summary>

目前是 Codex。工蜂要能正常访问 OpenAI，网络需要你自己准备；HiveLAN 只负责把电脑连起来。

</details>

<details>
<summary><b>只能用 Mac 吗？</b></summary>

目前只支持 macOS。Windows 还在做。

</details>

<details>
<summary><b>电脑要一直开着吗？</b></summary>

干活期间，蜂王和工蜂都要开着、不要睡眠。

</details>

<details>
<summary><b>卡住了怎么办？</b></summary>

直接在主力电脑的对话里告诉 AI 卡在哪一步。解决不了就[提一个 Issue](https://github.com/chenccc1001/HiveLAN/issues)。

</details>

---

<sub>详细步骤见 [hive/README.md](hive/README.md)，设计思路见 [docs/00-设计-v3.md](docs/00-设计-v3.md)。HiveLAN 不是 Tailscale、Orca、OpenAI、Anthropic、Google 等产品的官方项目；动画中的 Codex、Claude、Antigravity 图标归各自所有者，仅用于标识。以 [MIT](LICENSE) 许可发布。</sub>
