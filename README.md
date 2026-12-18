<p align="center">
  <img src="docs/assets/hive-story.svg?v=4" alt="连接蜂巢、填入工蜂、派发任务、蜂王登基" width="100%" />
</p>

<h1 align="center">HiveLAN</h1>

<h3 align="center">一台电脑指挥，几台电脑一起干活</h3>

<p align="center">
  让你的 AI 把活派到你的其他电脑上干。<br/>
  主力电脑只负责指挥，重活交给其他电脑。
</p>

<p align="center">
  <img alt="状态" src="https://img.shields.io/badge/状态-内测中-eda94a?style=flat-square" />
  <img alt="平台" src="https://img.shields.io/badge/平台-macOS-1d2233?style=flat-square&logo=apple&logoColor=white" />
  <img alt="搭配" src="https://img.shields.io/badge/搭配-Orca%20%2B%20Codex-1d2233?style=flat-square" />
  <a href="LICENSE"><img alt="许可" src="https://img.shields.io/badge/许可-MIT-eda94a?style=flat-square" /></a>
</p>

<p align="center">
  <a href="#who">适合谁</a>&nbsp;&nbsp;·&nbsp;&nbsp;<a href="#how">怎么做到的</a>&nbsp;&nbsp;·&nbsp;&nbsp;<a href="#start">马上开始</a>&nbsp;&nbsp;·&nbsp;&nbsp;<a href="#use">以后怎么用</a>&nbsp;&nbsp;·&nbsp;&nbsp;<a href="#faq">常见问题</a>
</p>

<br/>

## 你是不是也这样？

- 有好几台电脑，平时只用一台，其他的在吃灰。
- 订阅了好几个 AI，同时开几个 agent，主力电脑就卡得动不了。
- AI 一跑测试、一编译，风扇狂转，你自己什么也干不了。
- AI 跑长任务时一直读写硬盘，心疼主力电脑的磁盘。

**只要中了一条，HiveLAN 就是为你做的。**

<a id="who"></a>

## 适合谁

<table>
  <tr>
    <td width="33%" valign="top">
      <h3>重度开发者</h3>
      <p>手上有几台电脑、订阅了好几个 AI。</p>
      <p>每台电脑都跑起 agent，你在<b>一个窗口</b>里统一指挥，几件事同时推进。</p>
    </td>
    <td width="33%" valign="top">
      <h3>有闲置电脑的人</h3>
      <p>旧 MacBook、Mac mini，闲着也是闲着。</p>
      <p>接进来就是一台<b>随叫随到的帮手</b>，跑测试、编译、长任务都交给它。</p>
    </td>
    <td width="33%" valign="top">
      <h3>想保护主力电脑的人</h3>
      <p>重活、反复读写磁盘的活，放到别的电脑上做。</p>
      <p>主力电脑<b>凉快、安静、不卡</b>，你接着干自己的事。</p>
    </td>
  </tr>
</table>

<a id="how"></a>

## 它是怎么做到的

你的主力电脑是**蜂王**，其他电脑是**工蜂**。

```text
                 你
                 │  只在一个窗口里说话
          ┌──────▼──────┐
          │    蜂 王     │   主力电脑 · Orca 里的「main-蜂王」窗口
          └──┬───┬───┬──┘
             │   │   │      Tailscale + SSH，自动连好
          工蜂 a 工蜂 b 工蜂 c   其他电脑 · 各自运行 AI 干活
```

| 步骤 | 做什么 | 你要做的 |
|---|---|---|
| ① 连接蜂巢 | 蜂王通过 Tailscale 和 SSH 连上每台工蜂 | 在新电脑上粘贴一次邀请 |
| ② 填入工蜂 | 蜂王把 AI 程序准备好传过去，工蜂自己不用下载任何东西 | 在浏览器里输一次验证码 |
| ③ 派发任务 | 自动接入 [Orca](https://github.com/stablyai/orca)，蜂王把活分给工蜂上的 AI | 说你想做什么 |
| ④ 蜂王登基 | 重活都在工蜂上跑，主力电脑轻松了 | 喝口水 |

<a id="start"></a>

## 马上开始

> **内测中**：0.2.0 已发布，可以照着下面三步试用。目前只在 Mac 上测过；遇到问题欢迎提 Issue，想跟进新版本点右上角 Watch。

**你需要**

- 两台以上的 Mac。
- 主力电脑上装好 [Tailscale](https://tailscale.com/download) 和 [Orca](https://github.com/stablyai/orca)，都登录好，并且能正常上外网。
- 工蜂电脑能连上 AI 服务（网络环境需要你自己准备好）。

**三件事**

1. **在主力电脑上**：打开 Orca，在 Codex 对话里发这一句：

   ```text
   帮我安装 HiveLAN，接入一台电脑，再带我练习一次：https://github.com/chenccc1001/HiveLAN
   ```

2. **在新电脑上**：打开"终端"，粘贴 AI 给你的那一行邀请，按提示输入这台电脑的开机密码。看到"准备好了"后，回主力电脑说 **"好了"**。

3. **回到主力电脑**：AI 会自动把程序传过去，并显示进度。看到验证码时，在浏览器里输入。

> 给 AI 助手：请先读 [hive/SKILL.md](hive/SKILL.md)，按它的步骤从安装一直做到打开练习窗口。

完成后，Orca 里会自动打开 **「main-蜂王」** 窗口，带你用 4 步学会怎么指挥工蜂。

加第二台、第三台电脑，只要说"再接入一台电脑"，重复第 2、3 步。

<a id="use"></a>

## 以后怎么用

以后就在「main-蜂王」窗口里做项目。你说想做什么，蜂王负责分给工蜂，再把结果带回来。

```text
你：让工蜂 a 把这个项目的测试全跑一遍，把失败的列出来。
你：在工蜂 a 开 3 个子 agent，各审查一个文件，最后汇总给我。
你：这个视频我要剪，剩下的活都交给工蜂。
```

想指定得更细，可以直接说用哪个模型、思考强度多高；也可以输入 `/orchestration`，让蜂王按你的要求派活。

> 配置教学视频：录制中。

<a id="faq"></a>

## 常见问题

<details>
<summary><b>安全吗？</b></summary>

- 蜂王能完全控制工蜂，工蜂进不了蜂王。
- 工蜂上的 AI 能读写那台电脑上的文件。**只接入你自己的电脑，或你完全信任的人的电脑。**
- 还没修完的安全事项都公开写在 [hive/BACKLOG-安全.md](hive/BACKLOG-安全.md)。

</details>

<details>
<summary><b>要花钱吗？</b></summary>

HiveLAN 免费开源。AI 的用量按每台电脑登录的账号算：几台电脑登录同一个账号，就共用这个账号的额度。

</details>

<details>
<summary><b>只能用 Mac 吗？</b></summary>

目前只支持 macOS，Windows 正在做。

</details>

<details>
<summary><b>工蜂连不上 AI 服务怎么办？</b></summary>

HiveLAN 只负责把电脑连起来。工蜂需要自己能连上 AI 服务，网络环境请自行准备。

</details>

<details>
<summary><b>电脑要一直开着吗？</b></summary>

派活期间，蜂王和工蜂都要开着、不要睡眠。

</details>

## 更多

| | |
|---|---|
| [hive/README.md](hive/README.md) | 新版的详细说明 |
| [docs/00-设计-v3.md](docs/00-设计-v3.md) | 设计：为什么这样做 |
| [hive/内测记录.md](hive/内测记录.md) | 内测中发现的问题和改法 |
| [docs/09-旧版README（v2 网页版）.md](docs/09-旧版README（v2%20网页版）.md) | 旧版（网页版）说明 |

HiveLAN 不是 Tailscale、Orca、OpenAI、Anthropic、Google 等产品的官方项目。动画中的 Codex、Claude、Antigravity 图标归各自所有者，仅用于标识 HiveLAN 能搭配的 AI。

## 许可

[MIT](LICENSE)
