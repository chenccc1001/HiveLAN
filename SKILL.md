---
name: hivelan
description: 把活派到用户自己的另一台电脑上，用那台电脑的 Codex / Claude 干（重活、长任务、独立评审）；也用来安装 HiveLAN、把新电脑加进来。用户说"放到别的电脑/帮手电脑上做""让另一台跑""加一台电脑""安装 HiveLAN"时使用。
---

# HiveLAN：让用户自己的几台电脑一起干活

用户多半不懂技术。和用户说话用大白话，不要提 tailnet、MCP、token 这类词。

## 一、安装（用户把这个仓库丢给你、或说"帮我安装 HiveLAN"时）

仅支持 macOS。

1. 把仓库克隆到 `~/HiveLAN-src`（已经有就 `git pull`）。
2. 用户给了**配对码**（像 `ABCD-EFGH`，来自指挥电脑网页上复制的那句话）→ 这台是**帮手电脑**：
   `bash ~/HiveLAN-src/scripts/install.sh --pair <配对码>`
   没有配对码 → 这台是**指挥电脑**：`bash ~/HiveLAN-src/scripts/install.sh`
3. 第一次编译要几分钟，耐心等完。失败时把最后几行错误用大白话告诉用户；常见原因是网络（让用户打开代理软件的"系统代理"再试）。
4. 装完会自动打开网页。然后运行 `~/.local/bin/hivelan status` 看结果，再告诉用户：
   - **指挥电脑**：「装好了。在打开的网页上点 ✓，按步骤把第一台帮手电脑加进来。」
   - **帮手电脑**：「装好了。回到你的指挥电脑，网页会自动往下走。」如果 status 显示"还没登录"，而且指挥电脑的网页上一直没出现"发现了这台电脑"（两台不在同一个 Wi-Fi 时会这样）：把 status 里的**登录链接**发给用户，让他在指挥电脑的浏览器里打开，用和指挥电脑同一个账号登录。

不要修改用户别的设置；不要用 sudo。

## 二、派活（已经装好以后）

先看有哪些电脑：`~/.local/bin/hivelan status`

派活：
```sh
~/.local/bin/hivelan dispatch "完整、独立的任务说明"            # 自动挑最闲的帮手
~/.local/bin/hivelan dispatch -computer <名字> -agent codex "…"  # 指定电脑 / agent
~/.local/bin/hivelan dispatch -review "原始问题和材料"           # 独立评审：对方只读
~/.local/bin/hivelan dispatch -repo <git 地址> -commit <版本> "…" # 在某个仓库的指定版本里干
```
它会打印"查看结果"那一行，照着运行（可以重复运行，直到状态是 done / failed / canceled）：
```sh
~/.local/bin/hivelan job <电脑编号> <活的编号> -wait 30
```

要点：
- 那台电脑上的 agent **看不到这次对话和这台电脑的文件**：任务说明要写完整（目标、材料、怎么算做完）。
- 本地没提交的改动不会带过去；需要的话先提交并推送，再用 `-repo/-commit`。
- **独立评审**时只给原始问题和材料，不要写你自己的结论。
- 还在跑就继续查，**不要重复派同一个活**。
- 用的是那台电脑上 agent 的额度。
- 如果你自己就是被派来干活的（环境变量 `HIVELAN_JOB` 存在），不要再往外派活。

## 三、其他

- 加电脑、看电脑忙不忙、暂停接活：`~/.local/bin/hivelan open` 打开网页。
- 出问题：`~/.local/bin/hivelan doctor`，把结果用大白话转告用户。
- 停止：`~/.local/bin/hivelan down`。
