# 接入另一台电脑，练习第一次分工

<p>
  <a href="README_EN.md"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/Read_in-English-eda94a?labelColor=3a4158&style=flat-square" /><img alt="Read in English" src="https://img.shields.io/badge/Read_in-English-eda94a?labelColor=1d2233&style=flat-square" /></picture></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="../docs/assets/start-steps-mobile-dark.svg?v=3" />
    <source media="(prefers-color-scheme: dark)" srcset="../docs/assets/start-steps-dark.svg?v=2" />
    <source media="(max-width: 600px)" srcset="../docs/assets/start-steps-mobile.svg?v=3" />
    <img src="../docs/assets/start-steps.svg?v=5" width="100%" alt="在主力电脑发一句话，到另一台电脑粘贴一行邀请，再回主力电脑看蜂王第一次派活。" />
  </picture>
</p>

这页是[首页「开始」](../README.md#开始)三步的详细版。照首页做顺利的话不用看这页；哪一步卡住了，就来对应的一节找你看到的那句话。

主力电脑上的 Codex 是**蜂王**，负责派活、核对结果。另一台电脑上的 Codex 是**工蜂**，做完就报回来。两台可以都是 Mac，都是 Windows，也可以一台一种。只接入自己管理、彼此信任的电脑，原因见[接入后另一台电脑会开放什么](#接入后另一台电脑会开放什么)。

**本页：** [主力电脑发一句话](#主力电脑发一句话) · [另一台粘贴一行](#另一台粘贴一行) · [看第一次派活](#看第一次派活) · [接入后会开放什么](#接入后另一台电脑会开放什么) · [更新、换电脑和卸载](#更新换电脑和卸载)

<br>

## 主力电脑发一句话

1. 两台电脑都联网。是笔记本的话，插上电源、别合盖子。
   - **Mac** 要 macOS 13.5 或更新版本（看苹果菜单 →「关于本机」）。
   - **Windows** 推荐用 Windows 11。还在用 Windows 10 的话，先更新到最新，要 64 位的 22H2。按 <kbd>Win</kbd> + <kbd>R</kbd>，输入 `winver` 回车就能看到版本。是不是 64 位，看「设置 → 系统 → 关于」里的「系统类型」。早于 1809 的电脑不能当工蜂，1809 到 21H2 尚未实测。

   另一台要用平时装软件的那个账号（管理员）登录，浏览器能打开 chatgpt.com。是 Mac 的话，这个账号要有开机密码，接入时要输。没设过就先到「系统设置 → 用户与群组」，点账号旁边的 ⓘ，再点「更改…」设一个。

   另一台要是靠代理软件上网，打开那个软件的「TUN」模式（也叫「虚拟网卡」或「增强模式」）。只开「系统代理」的话，网页能打开，工蜂的 Codex 却连不上。
2. 只在主力电脑上安装 Tailscale（[Mac 版](https://tailscale.com/download/mac) · [Windows 版](https://tailscale.com/download/windows)），用苹果、微软或谷歌账号登录并连接，它不能用邮箱注册。Mac 说它想用网络扩展时，点「打开系统设置」，在那里允许它；问 VPN 时点「允许」。Windows 上装好后会看到英文的欢迎窗口，点「Get Started」再登录。另一台别装，接入时会自动装上。
3. 在主力电脑上安装 Orca。
   - **Mac** 下载 [Apple 芯片版](https://github.com/stablyai/orca/releases/latest/download/orca-macos-arm64.dmg)或 [Intel 芯片版](https://github.com/stablyai/orca/releases/latest/download/orca-macos-x64.dmg)，是哪种芯片看苹果菜单 →「关于本机」。打开下载的文件，把 Orca 拖进「应用程序」，再从那里打开。
   - **Windows** 下载[安装程序](https://github.com/stablyai/orca/releases/latest/download/orca-windows-setup.exe)，双击它，等几分钟，装好后 Orca 会自己打开。以后双击桌面上的 Orca 图标打开。
   - 下载太慢或打不开，就换 Orca 官网的地址，文件是一样的：[Apple 芯片版](https://downloads.orca.dev/latest/orca-macos-arm64.dmg) · [Intel 芯片版](https://downloads.orca.dev/latest/orca-macos-x64.dmg) · [Windows 版](https://downloads.orca.dev/latest/orca-windows-setup.exe)。
4. 第一次打开 Orca，选「聊天界面」，默认智能体选 Codex，其他几页点「继续」。接着点「安装 Codex」，装好后点「登录」，在打开的网页里用 ChatGPT 账号登录。Windows 上网页可能开在 Orca 后面，点任务栏上变红的浏览器图标就能看到。

   <picture>
     <source media="(max-width: 600px)" srcset="../docs/assets/guide/orca-first-mobile.webp" />
     <img src="../docs/assets/guide/orca-first.webp" width="100%" alt="第一次打开 Orca 要点的三处：一，选「聊天界面」，点「继续」；二，默认智能体选「Codex」，后面几页都点「继续」；三，点「安装 Codex」，装好后点「登录」。" />
   </picture>

5. 回到 Orca，点顶部的「Codex Chat」标签，弹出的介绍卡片点 × 关掉，别的标签不用管。对 Codex 说「你好」，能收到回复就行。以后找不到这个聊天，就点顶部标签栏的「＋」，再点「Codex」新开一个。
6. 把下面这句话发过去：

   ```text
   帮我安装 HiveLAN，接入一台电脑，再带我练习一次：https://github.com/chenccc1001/HiveLAN
   ```

   中途要是请你批准，点允许就行。

7. 第一次会先要一把「管理钥匙」，有了它，主力电脑才能替你发邀请。以后过期了才会再要。
   - 打开 [Tailscale 钥匙页](https://login.tailscale.com/admin/settings/keys)，用主力电脑 Tailscale 的那个账号登录。
   - 找到「API access tokens」，点「Generate access token」，其他选项保持默认，复制生成的钥匙。
   - 主力电脑会弹出「请先点一下下面的框，再把刚生成的管理钥匙粘贴进去，不要发到聊天里。」照它说的，先点一下框，粘贴后点「好」（Windows 上是「确定」）。
8. 接着它会问另一台是 Mac 还是 Windows，照实回答。
9. 弹出邀请窗口时，看你是哪一种：
   - **两台都是 Mac，又登录同一个 Apple 账户（Apple ID）：** 先去另一台，按 <kbd>⌘</kbd> + <kbd>空格</kbd> 搜「终端」并打开。再回来点「复制邀请」，两分钟内过去粘贴。
   - **其他情况：** 点「存成文件」，会打开一个文件夹，里面的「工蜂 a 的邀请」就是。用 U 盘，或者你平时传文件的办法，把它拿到另一台电脑，打开，按 <kbd>Ctrl</kbd> + <kbd>A</kbd>、<kbd>Ctrl</kbd> + <kbd>C</kbd>（Mac 是 <kbd>⌘</kbd> + <kbd>A</kbd>、<kbd>⌘</kbd> + <kbd>C</kbd>）复制整条。
10. 邀请从首次生成起一小时内有效，只能用一次。只给你自己的另一台电脑用，别发给别人。

**看到邀请窗口就对了。**

<details>
<summary>Orca 显示「无法安装 Codex」</summary>

先点「重试」。还是下载不了，就换成 Codex 官方的装法。

如果主力电脑是 Mac：

1. 按 <kbd>⌘</kbd> + <kbd>空格</kbd>，搜「终端」并打开。粘贴下面这一行，弹出「已阻止粘贴」就点「仍然粘贴」。按 <kbd>回车</kbd>，等到最后显示 `Codex CLI … installed successfully.`，就是装好了。

   ```bash
   ( if script=$(curl -qfsSL --connect-timeout 10 --max-time 30 https://chatgpt.com/codex/install.sh) && [ -n "$script" ]; then printf '%s\n' "$script" | CODEX_NON_INTERACTIVE=1 sh; else echo '没能下载 Codex 安装脚本。请检查网络后再试。' >&2; exit 1; fi )
   ```

2. 按 <kbd>⌘</kbd> + <kbd>Q</kbd> 退出 Orca，再重新打开，接着点「登录」。

如果主力电脑是 Windows：

1. 点「开始」，搜 `PowerShell`，打开「Windows PowerShell」。粘贴下面这一行，按 <kbd>回车</kbd>，等到最后显示 `Codex CLI … installed successfully.`，就是装好了。

   ```powershell
   $env:CODEX_NON_INTERACTIVE='1'; powershell -ExecutionPolicy ByPass -c "irm https://chatgpt.com/codex/install.ps1 | iex"
   ```

2. 关掉 Orca 的窗口，问「关闭窗口？」就点「关闭」。再双击桌面上的 Orca 图标重新打开，接着点「登录」。

</details>

<details>
<summary>弹出「命令行开发者工具」窗口</summary>

全新的 Mac 上，两台都可能弹出这个窗口，写着「“git”命令需要使用命令行开发者工具」。这是苹果自带的提示，因为 Orca 要用到里面的工具。

1. 点「安装」。
2. 要是说需要下载字体，点「跳过」。
3. 点「同意」。

它在后台下载安装，网络好时几分钟，不用等，也不影响练习。看到「软件已安装。」就点「完成」。一开始点了「取消」的话，以后还会再弹。

</details>

<details>
<summary>另一台电脑已经装了 Tailscale</summary>

- **是 Mac。** 接入程序会停下，不往下装。还要用那个 Tailscale 的话，这台就先别接。不用了，就点屏幕右上角的 Tailscale 图标，选 Quit，再打开「访达 → 应用程序」，把 Tailscale 拖进废纸篓，问要不要一起移除系统扩展就同意。然后把原来那条邀请再粘贴一次。
- **是 Windows。** 没登录过就直接用。已经登录过的，哪怕和主力电脑是同一个账号，也会请你先退出登录。

</details>

<details>
<summary>邀请粘贴不出来</summary>

**是「存成文件」带过去的：** 打开那个文件，全选、复制，再粘进「终端」或「PowerShell」，中间别加回车。两台 Mac 之间也可以用「隔空投送」传。（用 U 盘和「隔空投送」传，尚未实测。）

**两台 Mac 登录的是同一个 Apple 账户：** 复制的内容大约只留两分钟。先在另一台打开「终端」，再回主力电脑对 Codex 说「再发一次邀请」，点「复制邀请」，马上过去粘贴。还是不行，就看看两台是不是都打开了蓝牙、无线局域网和「接力」，或者改点「存成文件」。

</details>

<br>

## 另一台粘贴一行

**另一台是 Mac：**

1. 在另一台 Mac 按 <kbd>⌘</kbd> + <kbd>空格</kbd>，搜「终端」并打开。
2. 按 <kbd>⌘</kbd> + <kbd>V</kbd> 粘贴邀请。它会占好几行，这是正常的。弹出「已阻止粘贴」（有的写着「可能是恶意软件，已阻止粘贴」）时，确认这一行来自你自己的主力电脑，点「仍然粘贴」。再按 <kbd>回车</kbd>。
3. 看到「请输入这台 Mac 的开机密码：」时，输入这台 Mac 的开机密码，按 <kbd>回车</kbd>。输入时屏幕不会显示字符，这是正常的。
4. 等它依次显示「正在下载连接程序，可能要几分钟……」「正在加入网络……」「正在打开远程登录……」。下载慢时会显示「还在下载连接程序，已等 … 秒。」
5. 显示「准备好了」以后，再关这个「终端」窗口，回主力电脑看进度。

**另一台是 Windows：**

1. 点「开始」，搜 `PowerShell`，打开「Windows PowerShell」。
2. 按 <kbd>Ctrl</kbd> + <kbd>V</kbd> 粘贴邀请，按 <kbd>回车</kbd>。它会占好几行，这是正常的。
3. 屏幕变暗，问「你要允许此应用对你的设备进行更改吗？」时，点「是」。别直接按回车，默认选中的是「否」。

   <img src="../docs/assets/guide/uac.webp" width="380" alt="Windows 问「你要允许此应用对你的设备进行更改吗？」，要点左边的「是」，右边蓝色的「否」是默认选中的。" />

4. 会多开一个窗口，在里面下载安装 Git、Tailscale 和远程登录，一共约 250 MB，网慢时要十几分钟。两个窗口都别关，装完它自己会关。
5. 原来的窗口显示「准备好了」以后，回主力电脑看进度。

**显示「准备好了。回主力电脑看进度就行，这个窗口可以关了。」就对了。**

<details>
<summary>Windows 上显示了别的提示</summary>

提示里一般写了怎么做，照做就行。这几句多说一点：

| 显示 | 怎么办 |
|---|---|
| 弹出警告「您将粘贴包含多行的文本……」 | 点「仍然粘贴」，再按回车。 |
| 一粘贴就出来一大片红字 | 邀请中间多了回车，或者没复制全。重新复制整条，再粘贴。 |
| 「此时不应有 &。」 | 打开的是「命令提示符」。关掉它，照第 1 步打开「Windows PowerShell」再粘贴。 |
| 「没有得到允许，什么都没装。……」 | 刚才点了「否」。再粘贴一次邀请，问的时候点「是」。 |
| 「这台电脑还没加入。……」 | 回主力电脑，对 Codex 说「加入失败」。它会换一条新邀请，到这里再粘贴一次。 |
| 「没能接好这台电脑。……」，下面有一段英文 | 照它说的，先把原来那条再粘贴一次。还是这样，就给窗口拍张照，发给主力电脑上的 Codex。换邀请没有用。 |
| 「这台电脑连不上 Tailscale。……」 | 检查这台电脑的网络，靠代理软件上网就打开它的「TUN」模式。再把原来那条粘贴一次。 |
| 「这台电脑登录的是公司或学校账号……」 | Windows 不让这种账号远程登录。换用这台电脑上的本地管理员账号，再粘贴一次。 |
| 「这台电脑的 Tailscale 已经登录了别的名字或账号。……」 | 点屏幕右下角的「^」，点 Tailscale 图标（九个小圆点），再点账号那一行，选 Log out。然后再粘贴一次。 |

</details>

<details>
<summary>Mac 的终端显示了别的提示</summary>

提示里一般写了怎么做，照做就行。这几句多说一点：

| 终端显示 | 怎么办 |
|---|---|
| 「这台 Mac 的系统是 …，太旧了。」 | 这时还没装连接程序。先用「软件更新」升级到 macOS 13.5 或更新版本。升级后再粘贴邀请。邀请从发出起超过一小时了，就回主力电脑请 Codex 再发一条。升不上去的话，换一台电脑当工蜂。 |
| `Sorry, try again.` | 密码输错了。重新输入这台 Mac 的开机密码，按 <kbd>回车</kbd>。从没设过密码的话，按[第一步](#主力电脑发一句话)的办法设一个，再粘贴一次邀请。 |
| 「请在“系统设置 → 通用 → 共享”打开“远程登录”……」 | 照着打开，再回到这个「终端」按 <kbd>回车</kbd>，它才会接着做。 |
| 「没有取得管理员权限，请用管理员账号重试。」 | 多半是当前账号不是管理员。换管理员账号登录这台 Mac 后再试。 |
| 「这台电脑还没加入。……」 | 回主力电脑，对 Codex 说「加入失败」。它会换一条新邀请，到这里再粘贴一次。 |
| 「这台电脑连不上 Tailscale。……」 | 检查这台 Mac 的网络，靠代理软件上网就打开它的「TUN」模式。再把原来那条粘贴一次。 |
| 「这台电脑已装了 Tailscale……」 | 见上面「另一台电脑已经装了 Tailscale」。 |

</details>

<details>
<summary>Codex 说「我先暂停等候」</summary>

Codex 等了很久才会停下，原话是「我先暂停等候。请看看另一台电脑（工蜂 a），显示‘准备好了’就回来说‘继续’，显示别的就把那句话告诉我。」那边还在下载或安装，就等它显示「准备好了」再回来说，别重启它。没看到这句话就不用回复，Codex 会自己等。

</details>

<br>

## 看第一次派活

1. 回到主力电脑原来的对话。Codex 会自己等连接、传文件、检查工蜂的 Codex 登录，你不用操作。
2. 第一次接入一般会弹出「登录工蜂 Codex」，照下面折叠里的步骤做。那台已经登录过 Codex 就不会弹。
3. 登录好以后，屏幕右上角会弹出一个小窗口，请你在 Orca 里点一下「连接」。照它写的做，或者看下面的折叠。它自己关掉后，点左上角的「返回应用」回到聊天，等 Codex 说「工蜂 a 接好了」。
4. 接着 Codex 会打开新对话「main-蜂王」（电脑是英文界面的，就叫 main-queen），自动派一次练习：工蜂只看一眼练习文件夹，报回里面的文件名，不读内容。这次练习会用到工蜂那台电脑上登录的 Codex 账号额度。

**看到「工蜂 a 找到了〈名字〉，第一次派活成功。」就对了。** a 是你的工蜂名，〈名字〉是随机生成的示例卡名，像这样：

<img src="../docs/assets/guide/first-task.webp" width="560" alt="Orca 里的「main-蜂王」对话。工蜂 a 列完练习文件夹后，Codex 说「工蜂 a 找到了〈示例卡-4dA4XN〉，第一次派活成功。以后就在这里说想做什么。」" />

<details>
<summary>主力电脑弹出「登录工蜂 Codex」</summary>

1. 点「打开登录网页」，主力电脑的浏览器会打开 ChatGPT 的登录网页。
2. 登录你自己的 ChatGPT 账号，照网页提示确认。工蜂干活，用的就是这个账号的额度。
3. 网页写着「Signed in to Codex」（已登录 Codex），就可以关掉它。过几秒，Codex 会接着往下做。

| 你看到的 | 怎么办 |
|---|---|
| 网页写着「Sign-in could not be completed」 | 多半是另一台电脑连不上 OpenAI。那台靠代理软件上网的话，打开它的「TUN」模式（也叫「虚拟网卡」），再对 Codex 说「继续登录」。 |
| 网页不小心关了，或者打不开了 | 对 Codex 说「继续登录」，它会打开一张新的。 |
| Codex 请你到那台电脑上登录 | 到那台电脑，Mac 打开「终端」；Windows 先重启，再打开「PowerShell」。输入 `codex login` 按 <kbd>回车</kbd>，在弹出的网页里登录。好了回来说「继续」。 |

</details>

<details>
<summary>右上角的小窗口请你点「连接」</summary>

Orca 会自己认出刚接好的电脑，只差你点一下。界面是英文的话，按括号里的名称找。

<img src="../docs/assets/guide/connect.webp" width="100%" alt="Orca 的「远程主机」设置页。一，点左下角的齿轮；二，点左边的「远程主机」；三，点「hive-a」那一行右边的「连接」。右上角是写着这几步的小窗口。" />

1. 点 Orca 左下角的齿轮，弹出菜单就再点「设置」（Settings）。
2. 点左边的「远程主机」（Remote hosts）。
3. 往下找到「hive-a」那一行，把鼠标移上去，右边才会出现「连接」（Connect），点它。a 是你的工蜂名。

小窗口自己关掉后，点左上角的「返回应用」（Back to app）回到聊天。Orca 还要在那台电脑上准备一会儿，等 Codex 说「工蜂 a 接好了」。

| 你看到的 | 怎么办 |
|---|---|
| 没有「hive-a」这一行 | 点它上面的「同步 ~/.ssh/config」（Sync ~/.ssh/config）。还是没有，就点小窗口里的「还是没有 hive-a」。它会再弹一次，照新写的找。 |
| 那一行叫「工蜂 a」 | 以前用旧版接的，就点这一行。 |
| 小窗口挡住了要点的地方 | 按住它的边拖到旁边。 |
| 小窗口被关掉了 | 对 Codex 说「继续」。 |
| 点了「连接」，那一行写着「错误」和一段红色的英文 | 没连上。看看另一台电脑是不是睡着了、断网了，再回聊天，照 Codex 说的做。 |

</details>

<details>
<summary>Codex 说「工蜂 a 现在连不上」</summary>

确认另一台电脑开着、联网、没有睡着。刚重启过的话，在那台上输一次开机密码。再回原来的对话说「继续」。

</details>

<details>
<summary>派出去五分钟了，还没有回报</summary>

对「main-蜂王」说「怎么还没有回报」，它会去看工蜂停在哪里。要是说工蜂连不上网，先检查那台电脑的网络。靠代理软件上网的话，打开那个软件的「TUN」模式（也叫「虚拟网卡」或「增强模式」）。网络好了，工蜂会自己接着做，不用重新派。要是请你重新登录工蜂的 Codex，照上面登录的那几步再做一次。

</details>

以后在「main-蜂王」里[接着派活](../README.md#以后怎么用)。**两台电脑的文件不会自动同步。** 文件在主力电脑上，就告诉蜂王放在哪，它会送一份给工蜂，做好的再取回主力电脑的桌面。文件本来就在工蜂那台上的话，放哪里见下面。要用的工具得先在工蜂那台装好。想再加一台，就说「再接入一台电脑」。

**那台电脑重启以后，会自己连回来，不用重新接入，也不用登录。** 只有开了「文件保险箱」的 Mac 例外，要先在那台 Mac 上输一次开机密码。新装的 macOS 26 默认开着它。

<details>
<summary>另一台电脑插着电还是睡着了，或者想改回来</summary>

睡着的电脑接不到活。所以加入时会把它设成插着电就不自己睡着，屏幕照样会关。0.5 版和更早接好的没有这样设，要照下面自己改一次。想改回来，也在这些地方：

- **台式 Mac，比如 Mac mini。** 在那台 Mac 打开「系统设置 → 能耗」（macOS 14 和更早叫「节能」），打开「显示器关闭时，防止自动进入睡眠」。屏幕照样会关。
- **Mac 笔记本。** 打开「系统设置 → 电池」，点「选项…」，打开「使用电源适配器供电且显示器关闭时，防止自动进入睡眠」。要一直插着电源，合上盖子还是会睡。
- **Windows 11。** 打开「设置 → 系统 → 电源」（笔记本上叫「电源和电池」），点开名字里有「睡眠」的那一项，把插电时的睡眠改成「从不」。
- **Windows 10。** 打开「设置 → 系统 → 电源和睡眠」，把插电时的睡眠改成「从不」。

Windows 笔记本也要一直插着电源，别合盖子。（Mac 上的名称在 macOS 15 和 27 上核对过，别的版本可能略有不同。Windows 上只核对过没有电池的 Windows 11。）

</details>

<details>
<summary>Mac 工蜂说看不到文件，或者没有权限</summary>

工蜂是通过「远程登录」进去干活的，macOS 可能不让它看「桌面」「文稿」「下载」。先看看那台 Mac 的屏幕，有窗口问能不能访问文件夹，就点「允许」。没有窗口的话，两个办法选一个：

- **换个地方放（推荐）。** 在那台 Mac 的「访达」菜单点「前往 → 个人」，在里面新建一个文件夹，把文件放进去，再告诉 Codex 文件夹的名字。
- **允许它看。** 在那台 Mac 打开「系统设置 → 通用 → 共享」，点「远程登录」旁边的 ⓘ，打开「允许远程用户对磁盘进行完全访问」。这样工蜂能看到那台 Mac 上的所有文件。

（在真的 Mac 上查过，有这项权限时，这三个文件夹都看得到。没有权限时会不会弹窗，尚未实测。）

</details>

<br>

## 接入后另一台电脑会开放什么

一句话：**主力电脑能控制另一台电脑，HiveLAN 不会让它反过来控制主力电脑。** 所以只接入自己管理、彼此信任的电脑。

**另一台电脑（工蜂）上会多出这些：**

- **「远程登录」被打开。** 这是系统自带的功能（技术上叫 SSH），让别的电脑通过网络登录这一台。Windows 上原来没有的话，会装上微软的 OpenSSH，并且只允许从 Tailscale 网络进来。
- **主力电脑的钥匙。** 接入程序把主力电脑的一把钥匙加进这台电脑的登录名单。之后主力电脑不用密码就能登录它，在那里运行命令、读写文件。改名单前会先备份原来的名单。
- **Tailscale 连接程序。** 装成后台程序，让两台电脑隔着路由器也能找到对方。这台电脑会加入你的 Tailscale 网络，Codex 还会关掉它的登录过期，免得过一段时间就断开。
- **一份 Codex 和 HiveLAN 的小程序。** 那台 Mac 上自己装过 Codex 又不太旧的话，就直接用它，不另装。工蜂的 Codex 登录也留在这台电脑上。登录设置（Windows 上是当前账号的 PATH）里会多一项，让新开的窗口找得到 Codex（Windows 要重启以后），移除时会删掉。
- **Git（只有 Windows）。** 没装过才会装，Orca 和 HiveLAN 都要用它。
- **AI 在那里干活。** 派给工蜂的 Codex 在这台电脑上读写文件时，可能不会逐次询问你。
- **插着电时不会自己睡着。** 睡着了就派不了活。屏幕照样会关。用电池的笔记本，只在刚接入的两小时里不睡，方便传文件、登录和练习。

**不会做的事：**

- **工蜂之间不互相登录。** 每台工蜂只收到主力电脑的钥匙，没有登录其他工蜂的钥匙。
- **不打开主力电脑的「远程登录」。** HiveLAN 也不给工蜂登录主力电脑的钥匙。
- **密码和钥匙留在原处。** 另一台的密码只在它自己上面输入。Tailscale 管理钥匙只存在主力电脑上。

**怎么移除一台电脑：**

1. 等工蜂手上的任务结束。
2. 在主力电脑对 Codex 说「请移除工蜂 a」，把 a 换成实际名称。Codex 会先让 Orca 从那台电脑退出，删掉 Orca 里的那一行。再从那台电脑的登录名单里删掉主力电脑的钥匙，清除那里的 HiveLAN 设置。项目文件会保留。
3. Tailscale 里的设备记录要自己删，在 [Tailscale 设备页](https://login.tailscale.com/admin/machines)。
4. 移除不会关掉「远程登录」，也不会卸载 Tailscale 和 Git，插着电不睡的设置也留着（[改回来](#看第一次派活)）。不再需要的话，Mac 到「系统设置 → 通用 → 共享」自己关掉「远程登录」；Windows 到「设置 → 应用 → 安装的应用」（Windows 10 叫「应用和功能」），点「OpenSSH」右边的「…」，选「卸载」。那里没有，就点「开始」，搜「可选功能」，在里面移除「OpenSSH 服务器」。（「OpenSSH」这个名字在 Windows 11 上核对过，后一个还没有。）
5. 那台电脑上的 Codex 登录也会留着。电脑要转给别人的话，先抹掉它：Mac 在「系统设置 → 通用 → 传输或还原」，Windows 11 在「设置 → 系统 → 恢复 → 重置此电脑」，Windows 10 在「设置 → 更新和安全 → 恢复」。

用过旧版 HiveLAN 的话：旧版留下的权限（比如让工蜂互相登录的共用钥匙）不会自动撤销。怎么检查，见[尚未完成的安全改进](../docs/03-安全待办.md)。

<br>

## 更新、换电脑和卸载

**更新。** 让工蜂那几台开着、连上网，再在主力电脑上对 Codex 说：

```text
帮我更新 HiveLAN 和已接好的工蜂：https://github.com/chenccc1001/HiveLAN
```

它会先更新主力电脑，再逐台更新工蜂，最后说「HiveLAN 更新好了。」工蜂的 Codex 有新版时也一起换，每台要传一百多 MB，得等一会儿。已接好的工蜂、钥匙和练习文件夹都会留着，不用重新接。哪台没更新成，它会告诉你。等那台连上网，再说一次就行。

Orca 有时会提示工蜂的 Codex 可以更新，点了又说更新失败。不用管它，工蜂的 Codex 跟着 HiveLAN 一起更新。那台 Mac 用的是你以前自己装的 Codex，才要照常自己更新。

**换主力电脑。** 先在旧的那台上[逐台移除工蜂](#接入后另一台电脑会开放什么)。新的那台登录同一个 Tailscale 账号，从[第一步](#主力电脑发一句话)做起，每台工蜂再粘贴一次新邀请。（尚未实测。）

**工蜂重装了系统。** 对 Codex 说「工蜂 a 重装过系统，请重新接入」。它会先删掉主力电脑上的旧记录，再用原来的名字发一条新邀请。（尚未实测。）

**卸载。** 在主力电脑上做。

1. [逐台移除工蜂](#接入后另一台电脑会开放什么)。
2. 对 Codex 说「请卸载 HiveLAN：<https://github.com/chenccc1001/HiveLAN>」。它会删掉 HiveLAN 的程序、设置和钥匙，项目文件、Orca 和 Tailscale 都留着。
3. 到 [Tailscale 钥匙页](https://login.tailscale.com/admin/settings/keys)撤销那把管理钥匙。
4. 主力电脑是 Windows 的话，自动装的 Git 也会留着，因为 Orca 还要用它。以后不用 Orca 了，再按 <kbd>Win</kbd> + <kbd>R</kbd>，输入 `%LOCALAPPDATA%\Programs` 回车，删掉里面的「Git」文件夹。它不在「安装的应用」里。

<br>

<details>
<summary>给 AI 助手的安装和卸载步骤（人不用看）</summary>

先读 [蜂王操作说明](SKILL.md)。更新照它的「更新 HiveLAN」做，也用下面的命令。下面两行仍有占位符时停止。主力电脑是 Mac 就运行第一行，是 Windows 就在 PowerShell 里运行第二行。安装成功后立即读 `~/.agents/skills/hive/SKILL.md`，按它核实钥匙、需要时打开弹窗，再发邀请。

```bash
( d=$(mktemp -d) || exit 1; trap 'rm -r "$d"' EXIT; u='https://github.com/chenccc1001/HiveLAN/releases/download/hive-0.5.0/hive-0.5.0.tar.gz'; for url in "https://gh-proxy.com/$u" "$u"; do if { curl -qfsSL --proto '=https' --connect-timeout 10 --max-time 30 -o "$d/pkg" "$url" && h=$(shasum -a 256 <"$d/pkg") && [ "${h%% *}" = '521c977699464eafa5748326616ec005b41fa8f6820e4202df3c1b1c1fa4c2f0' ] && tar -xzf "$d/pkg" -C "$d"; } 2>>"$d/download.log"; then /bin/bash "$d/hive/install.sh"; exit $?; fi; done; echo '暂时没装上。请稍后说“重试安装”。' >&2; exit 1 )
```

```powershell
& { $ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol='Tls12'; $u='https://github.com/chenccc1001/HiveLAN/releases/download/hive-0.5.0/hive-0.5.0.tar.gz'; $d="$env:LOCALAPPDATA\Temp\hive-$([guid]::NewGuid())"; New-Item -ItemType Directory $d | Out-Null; Push-Location -LiteralPath $d; try { foreach ($url in "https://gh-proxy.com/$u",$u) { & "$env:SystemRoot\System32\curl.exe" -q -fsL --ssl-no-revoke --proto '=https' --connect-timeout 10 --max-time 30 -o pkg $url; if ($LASTEXITCODE -ne 0) { continue }; if ((Get-FileHash pkg -Algorithm SHA256).Hash -eq '521c977699464eafa5748326616ec005b41fa8f6820e4202df3c1b1c1fa4c2f0') { & "$env:SystemRoot\System32\tar.exe" -xzf pkg; if ($LASTEXITCODE -ne 0) { continue }; powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$d\hive\install.ps1"; return } }; '暂时没装上。请稍后说“重试安装”。' } finally { Pop-Location } }
```

本人要求卸载时，先用安装后的完整入口运行 `list`，还有工蜂就照 SKILL.md 逐台移除。再按上面的地址和摘要重新下载、核对并解压发布包，运行 `/bin/bash <解压位置>/hive/install.sh --uninstall`。Windows 用 Git 自带的 `bash.exe` 运行同一个文件，自动装的那份在 `$env:LOCALAPPDATA\Programs\Git\bin`。

</details>

<sub>从安装到第一次派活，已在 GitHub 的临时 Mac 和 Windows 上自动走通，两种电脑混着接也试过，其中 AI 和 Tailscale 账号是模拟的。家里的真电脑上，全流程尚未实测。</sub>
