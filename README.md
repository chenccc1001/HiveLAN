<p align="center">
  <img src="docs/assets/hive-story.svg?v=5" width="100%" alt="每个蜂巢格代表一台 Mac。蜂王把任务分给各台 Mac 上的工蜂，蜂蜜越多，电脑越忙。" />
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=1" />
    <img src="docs/assets/wordmark-light.svg?v=1" width="360" alt="HiveLAN" />
  </picture>
</p>

<h3 align="center">一台电脑指挥，几台电脑一起干活</h3>

<p align="center">
  <a href="#开始"><b>接入第一台 Mac</b></a> · <a href="#以后怎么用">看看能做什么</a> · <a href="README_EN.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><img alt="内测版本" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=%E5%86%85%E6%B5%8B&color=eda94a&style=flat-square" /></a>
  <img alt="macOS" src="https://img.shields.io/badge/macOS-1d2233?style=flat-square&logo=apple&logoColor=white" />
  <a href="LICENSE"><img alt="MIT 许可" src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-MIT-1d2233?style=flat-square" /></a>
</p>

## 适合谁

<p align="center">
  <img src="docs/assets/who-for.svg?v=1" width="100%" alt="让几台电脑分头干活，用上闲置的 Mac，给主力电脑减轻负担。" />
</p>

- **有几台 Mac、好几个 AI 订阅**，让 Codex 分头做事，在一个窗口看结果。
- **有台旧 Mac 闲着**，让它帮你跑测试，把没通过的列出来。
- **想给主力电脑的硬盘减负**，让另一台干重活，把生成的大文件留在那里。

**蜂王**是主力电脑上的 Codex，负责分派任务、核对结果。<br />
**工蜂**是其他电脑上的 Codex，接到任务就去做，做完报回来。

目前只支持 Mac 上的 Codex，图中其他 AI 图标仅作示意。

## 开始

- [ ] 两台 Mac 都开着，别让它们睡眠。另一台用管理员账号登录，能访问 OpenAI。
- [ ] 只在主力电脑装好 [Tailscale](https://tailscale.com/download/mac)，登录并连接，让两台电脑能找到彼此。
- [ ] 把最新版 [Orca](https://github.com/stablyai/orca) 拖进主力电脑的「应用程序」，从那里打开。

> **只接入自己管理、彼此信任的电脑。** 接入会开启另一台 Mac 的「远程登录」，主力电脑能控制它，AI 读写文件时可能不会逐次询问。[了解权限](docs/03-安全待办.md)

<p align="center">
  <img src="docs/assets/start-steps.svg?v=1" width="100%" alt="在主力电脑发一句话，到另一台 Mac 粘贴一行邀请，再回主力电脑看蜂王派出第一个任务。" />
</p>

在主力电脑的 Orca 里，打开本机的 Codex 对话，把下面这句话发过去。

```text
帮我安装 HiveLAN，接入一台电脑，再带我练习一次：https://github.com/chenccc1001/HiveLAN
```

**第一步　在主力电脑复制邀请**

按提示批准操作。如需在 Tailscale 网页生成管理钥匙，只把钥匙粘进弹窗，别发到聊天里。

在邀请弹窗点「复制邀请」。邀请从首次生成起一小时内有效，只能用一次，请勿转发。

**第二步　到另一台 Mac 粘贴邀请**

按 ⌘ + 空格，搜「终端」并打开。按 ⌘ + V 粘贴整行邀请，再按回车。如需密码，输入这台 Mac 的开机密码并按回车。输入时屏幕不会显示字符。

看到「准备好了」，就回主力电脑看进度。AI 会自己等，只有它提示暂停等候时，才在原对话说「继续」。

**第三步　回主力电脑看第一次分工**

如果需要登录，去 [ChatGPT 安全设置](https://chatgpt.com/settings/security)，在「应用安全」里打开「设备代码登录」。在弹窗点「获取验证码」，再点「复制并打开授权页」。把验证码粘到网页里，只确认自己发起的登录。

按提示确认 Orca 的连接权限。新对话「main-蜂王」会自动派出第一件活，让工蜂找一张示例卡。**工蜂报回的卡片名和蜂王记下的名字完全一样，才算成功。**

> 给 AI 助手：请先读 [hive/SKILL.md](hive/SKILL.md)，按它的步骤从安装一直做到打开练习窗口。

## 以后怎么用

<p align="center">
  <img src="docs/assets/chat-demo.svg?v=1" width="100%" alt="「main-蜂王」派工蜂找卡，工蜂报回卡片名，蜂王核对成功。接着，你可以在同一个窗口交代下一件事。" />
</p>

在「main-蜂王」里说就行。把「工蜂 a」换成你的工蜂名。

- 「请工蜂 a 数数练习文件夹里有几个文件。」
- 「让工蜂 a 跑一遍项目的测试，只告诉我哪些没通过。」
- 「请工蜂 a 找两位助手，一个检查说明书里的错别字，一个看看哪里读不懂。」

派活时可以指定用哪个模型、想得多仔细。想多接一台，就说「再接入一台电脑」。

## 常见问题

<details>
<summary><b>需要多份订阅吗？</b></summary>

不需要。HiveLAN 免费开源。练习和日常任务都用干活那台 Mac 上的 Codex 额度。几台 Mac 登录同一个账号，就共用这份额度。

</details>

<details>
<summary><b>另一台 Mac 粘贴不出来怎么办？</b></summary>

主力电脑的对话里也有一整行邀请。请私下把整行传到自己的另一台 Mac，再粘进「终端」。别发到群里或公开贴图。

</details>

<details>
<summary><b>项目文件会自动跟过去吗？</b></summary>

不会。练习文件夹由 HiveLAN 准备。做自己的项目时，先确认工蜂那台 Mac 上有要用的文件和工具。

</details>

<details>
<summary><b>工蜂能互相登录吗？</b></summary>

工蜂在同一个 Tailscale 网络里。HiveLAN 不会给它们互相登录的钥匙，也不会自动撤销旧版留下的权限。

</details>

<details>
<summary><b>卡住了怎么办？</b></summary>

回主力电脑，告诉 Codex 在哪台电脑、哪一步停住了。需要[反馈问题](https://github.com/chenccc1001/HiveLAN/issues)时，请隐去密码、钥匙、邀请、验证码和个人信息。

</details>

<details>
<summary><b>以后怎么移除一台电脑？</b></summary>

等任务结束，告诉 Codex 要移除哪台。项目文件会保留，Orca 和 Tailscale 里的设备记录需另行处理。

</details>

---

[回到开始](#开始) · [详细步骤](hive/README.md) · [设计说明](docs/00-设计-v3.md) · [反馈问题](https://github.com/chenccc1001/HiveLAN/issues)

<sub>内测中，双机全流程尚未实测。HiveLAN 是独立开源项目，与所提产品无官方关联。图标归各自权利人所有。以 <a href="LICENSE">MIT 许可</a>发布。</sub>
