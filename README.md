<p align="center">
  <img src="docs/assets/hive-story.svg?v=5" width="100%" alt="每个蜂巢格代表一台 Mac。蜂王把任务分给各台 Mac 上的工蜂，蜂蜜越多，电脑越忙。" /><br />
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=1" />
    <img src="docs/assets/wordmark-light.svg?v=1" width="360" alt="HiveLAN" />
  </picture><br />
  <strong>一台电脑指挥，几台电脑一起干活</strong><br />
  <a href="#开始"><b>接入另一台 Mac</b></a> · <a href="#以后怎么用">看看能做什么</a> · <a href="README_EN.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><img alt="内测版本" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=%E5%86%85%E6%B5%8B&color=eda94a&style=flat-square" /></a>
  <img alt="macOS" src="https://img.shields.io/badge/macOS-1d2233?style=flat-square&logo=apple&logoColor=white" />
  <a href="LICENSE"><img alt="MIT 许可" src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-MIT-1d2233?style=flat-square" /></a>
</p>

## 适合谁

目前只支持 Mac 上的 Codex，其他 AI 图标仅作示意。

<p align="center">
  <img src="docs/assets/who-for.svg?v=2" width="100%" alt="让几台电脑分头干活，用上闲置的 Mac，给主力电脑减轻负担。" />
</p>

- **有几台 Mac**，让它们分头做事，在一个对话里看结果。
- **有台旧 Mac 闲着**，让它跑测试，列出没通过的项目。
- **主力电脑空间紧张**，让另一台处理大文件，把结果留在那里。

主力电脑上的 Codex 是**蜂王**，负责分派任务、核对结果。其他 Mac 上的 Codex 是**工蜂**，做完就报回来。

## 开始

- **两台 Mac** 都要联网，保持唤醒。
- **另一台 Mac** 用管理员账号登录，确认能访问 OpenAI。若已装 Tailscale，接入程序会停下，请先告诉主力电脑上的 Codex，暂时别粘贴邀请。
- **主力电脑** 安装 [Tailscale](https://tailscale.com/download/mac)，登录并连接。把最新版 [Orca](https://github.com/stablyai/orca) 拖进「应用程序」，从那里打开。

> **只接入自己管理、彼此信任的电脑。** 接入会开启另一台 Mac 的「远程登录」，主力电脑能控制它，AI 读写文件时可能不会逐次询问。[了解权限](docs/03-安全待办.md)

<p align="center">
  <img src="docs/assets/start-steps.svg?v=3" width="100%" alt="在主力电脑发一句话，到另一台 Mac 粘贴一行邀请，再回主力电脑看蜂王派出第一个任务。" />
</p>

### 1. 主力电脑发一句话

在 Orca 里打开本机的 Codex 对话。点右上角的复制按钮，把下面这句话发过去。

```text
帮我安装 HiveLAN，接入一台电脑，再带我练习一次：https://github.com/chenccc1001/HiveLAN
```

按提示批准操作。如需在 Tailscale 网页生成管理钥匙，只把钥匙粘进主力电脑的弹窗，别发到聊天里。

在邀请弹窗点「复制邀请」。邀请从首次生成起一小时内有效，只能用一次，请勿转发。

### 2. 另一台粘贴一行

在另一台 Mac 按 ⌘ + 空格，搜「终端」并打开。按 ⌘ + V 粘贴整行邀请，按回车。粘贴不出来？请私下把主力电脑对话里的整行邀请传到这台 Mac。

如需密码，输入这台 Mac 的开机密码，按回车。输入时屏幕不会显示字符。若提示打开「远程登录」，[按详细步骤设置](hive/README.md#另一台粘贴一行)，再回到「终端」按回车。

看到「准备好了」就回主力电脑看进度。只有原对话显示「我先暂停等候」时，才回复「继续」。

### 3. 派出第一个任务

回到主力电脑。**只有提示登录时**，才需要下面两步。

1. 打开 [ChatGPT 安全设置](https://chatgpt.com/settings/security)，在「应用安全」里打开「设备代码登录」。已打开就跳过。
2. 在主力电脑弹窗点「获取验证码」，再点「复制并打开授权页」。把验证码粘到网页里，只确认自己发起的登录。

按提示确认 Orca 权限和首次连接。新对话「main-蜂王」会自动派出练习，用到工蜂的 Codex 额度。工蜂只列文件名。蜂王确认报回的文件名与示例卡名完全一致后，才会说 **「第一次派活成功」**。

## 以后怎么用

<p align="center">
  <img src="docs/assets/chat-demo.svg?v=3" width="100%" alt="「main-蜂王」派工蜂找卡，工蜂报回卡片名，蜂王核对成功。接着，你可以在同一个窗口交代下一件事。" />
</p>

**项目文件不会自动同步。** 要跑测试或检查说明书，先在工蜂那台 Mac 上准备好项目文件和工具。

在「main-蜂王」里试试下面三句话，把 a 换成你的工蜂名。

- 「请工蜂 a 开两位助手，一位告诉我练习文件夹叫什么，另一位数数里面有几个文件。」
- 「让工蜂 a 跑一遍项目的测试，只告诉我哪些没通过。」
- 「请工蜂 a 找两位助手，一个检查说明书里的错别字，一个看看哪里读不懂。」

派活时可以指定用哪个模型、想得多仔细。想再加一台，就说「再接入一台电脑」。

## 常见问题

<details>
<summary><b>需要多份订阅吗？</b></summary>

不需要。HiveLAN 免费开源。工蜂做任务会用到它登录的 Codex 账号额度。几台 Mac 用同一账号，就共用这份额度。

</details>

<details>
<summary><b>卡住了怎么办？</b></summary>

回主力电脑，告诉 Codex 在哪台电脑、哪一步停住了。比如「我在另一台 Mac，卡在打开远程登录这一步。」[反馈问题](https://github.com/chenccc1001/HiveLAN/issues)前请遮住密码、钥匙、邀请、验证码和个人信息。

</details>

<details>
<summary><b>怎么移除一台 Mac？</b></summary>

等任务结束后，对 Codex 说「请移除工蜂 a」，把 a 换成实际名称。项目文件会保留，Orca 和 Tailscale 的设备记录需另行移除。

</details>

---

[回到开始](#开始) · [详细步骤](hive/README.md) · [设计说明](docs/00-设计-v3.md) · [反馈问题](https://github.com/chenccc1001/HiveLAN/issues)

> 给 AI 助手：请先读 [hive/SKILL.md](hive/SKILL.md)，按它的步骤从安装一直做到打开练习窗口。

<sub>内测中，双机全流程尚未实测。HiveLAN 是独立开源项目，与所提产品无官方关联。图标归各自权利人所有。以 <a href="LICENSE">MIT 许可</a>发布。</sub>
