<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hive-story-en-dark.svg?v=2" />
    <img src="docs/assets/hive-story-en.svg?v=2" width="100%" alt="Each honeycomb cell is a computer. Connect the hive, add workers, dispatch tasks, crown the queen. More honey means a busier computer." />
  </picture><br />
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=2" />
    <img src="docs/assets/wordmark-light.svg?v=2" width="360" alt="HiveLAN" />
  </picture>
</p>

<h3 align="center">One chat for all your computers</h3>

<p align="center"><sub>Under the hood: Tailscale + SSH bring your other computer into Orca, and Codex on your main one sends it work. <a href="#how-it-works">See how it works</a></sub></p>

<p align="center">
  <a href="#start"><img src="docs/assets/btn-start-en.svg?v=2" height="52" alt="Connect a computer" /></a>
  <a href="#everyday-tasks"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/btn-more-en-dark.svg?v=1" /><img src="docs/assets/btn-more-en.svg?v=1" height="52" alt="See what it can do" /></picture></a>
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=beta&labelColor=3a4158&color=eda94a&style=flat-square" /><img alt="Beta release" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=beta&labelColor=1d2233&color=eda94a&style=flat-square" /></picture></a>
  <picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/platform-macOS%20%7C%20Windows-f3e6cc?labelColor=3a4158&style=flat-square" /><img alt="Platform: macOS and Windows" src="https://img.shields.io/badge/platform-macOS%20%7C%20Windows-f3e6cc?labelColor=1d2233&style=flat-square" /></picture>
  <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/license-MIT-f3e6cc?labelColor=3a4158&style=flat-square" /><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-f3e6cc?labelColor=1d2233&style=flat-square" /></picture></a>
  <a href="README.md"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/%E9%98%85%E8%AF%BB-%E4%B8%AD%E6%96%87-eda94a?labelColor=3a4158&style=flat-square" /><img alt="阅读中文版" src="https://img.shields.io/badge/%E9%98%85%E8%AF%BB-%E4%B8%AD%E6%96%87-eda94a?labelColor=1d2233&style=flat-square" /></picture></a>
</p>

<br>

## Who is it for?

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/who-for-en-mobile-dark.svg?v=2" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/who-for-en-dark.svg?v=2" />
    <source media="(max-width: 600px)" srcset="docs/assets/who-for-en-mobile.svg?v=2" />
    <img src="docs/assets/who-for-en.svg?v=2" width="100%" alt="Split work across computers, give an idle laptop a job, or take some load off your main one." />
  </picture><br />
  <sub>Runs on macOS and Windows, only with Codex for now, and its pop-up windows are still in Chinese. Other AI icons are illustrative.</sub>
</p>

- Split the work across your computers and get every result back in one chat.
- Have an idle old computer run the tests and report only the failures.
- Work on large files right where they are, without copying them to your main computer.
- Mix Macs and Windows PCs. Either can be the main computer.
- HiveLAN and Orca are free, Tailscale is free for personal use, and Codex uses your own ChatGPT account.

Codex is OpenAI's AI agent: it edits files and runs programs right on a computer. On your main computer it's the **queen**, handing out tasks and checking results. On the others it's a **worker** that reports back when it's done.

https://github.com/user-attachments/assets/73b24490-56d0-468c-b76d-c425997f7335

<p align="center"><sub>30-second intro. Tap the speaker icon for sound. If it won't play, reload the page.</sub></p>

<br>

## Start

> [!NOTE]
> Beta: the whole flow passes automated runs on temporary Macs and Windows machines, including mixed pairs, with stand-ins for the AI and the Tailscale account. Not yet tested end to end on real home computers. Codex replies in your language; HiveLAN's pop-up windows and the other computer's terminal are still in Chinese, so the steps below translate what you'll see.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/start-steps-en-mobile-dark.svg?v=3" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/start-steps-en-dark.svg?v=2" />
    <source media="(max-width: 600px)" srcset="docs/assets/start-steps-en-mobile.svg?v=3" />
    <img src="docs/assets/start-steps-en.svg?v=2" width="100%" alt="Send a message on your main computer, paste one line on the other one, then watch the first task start." />
  </picture>
</p>

**Before you start:**

- [ ] Both computers are online. Macs need macOS 13.5 or later. Windows 11 is best; if you're still on Windows 10, install all its updates first. If one is a laptop, plug it in and keep the lid open.
- [ ] On your main computer, install Tailscale ([Mac](https://tailscale.com/download/mac) · [Windows](https://tailscale.com/download/windows)), sign in with an Apple, Microsoft or Google account, and connect. If your Mac says Tailscale wants to use a network extension, click Open System Settings and allow it there. If it asks about a VPN, click Allow. It's free for personal use and lets your computers find each other across routers. Don't install it on the other one: that happens by itself when you connect it.
- [ ] On your main computer, install Orca. It's a free, open-source app that runs several AI chats in one window.
  - Mac: download it for [Apple silicon](https://github.com/stablyai/orca/releases/latest/download/orca-macos-arm64.dmg) or [Intel](https://github.com/stablyai/orca/releases/latest/download/orca-macos-x64.dmg) (Apple menu → About This Mac shows your chip), open the download, drag Orca to Applications, then open it.
  - Windows: download the [installer](https://github.com/stablyai/orca/releases/latest/download/orca-windows-setup.exe) and double-click it. After a few minutes, Orca opens by itself.
  - If GitHub is slow or won't open, get the same files from Orca's own site: [Apple silicon](https://downloads.orca.dev/latest/orca-macos-arm64.dmg) · [Intel](https://downloads.orca.dev/latest/orca-macos-x64.dmg) · [Windows](https://downloads.orca.dev/latest/orca-windows-setup.exe).
- [ ] Open Orca for the first time: choose **Chat UI**, pick **Codex** as the default agent, and click **Continue** on the other pages. Then click **Install Codex**. When it's done, click **Sign in** and use your ChatGPT account on the page that opens (on Windows, if you don't see it, click the browser icon highlighted on the taskbar). If it says “Couldn't install Codex” and **Try again** doesn't help, follow the macOS or Windows steps in [OpenAI's own instructions](https://developers.openai.com/codex/cli), then quit Orca, open it again and sign in.
- [ ] Back in Orca, click the **Codex Chat** tab at the top and close the intro card with ×. Say “hi” to Codex and get a reply.
- [ ] On the other computer, you're signed in with the account you normally install apps with (an administrator), and chatgpt.com opens in the browser. If it's a Mac, that account needs a login password. Never set one? Do it in System Settings → Users & Groups.
- [ ] If the other computer goes online through a proxy app, turn on the app's TUN mode (also called enhanced mode). With only the system proxy on, web pages open but the worker's Codex can't connect.

<details>
<summary>A window offers to install the “command line developer tools”</summary>

This can appear on either Mac if it's brand new. It's Apple's own prompt, because Orca uses one of these tools. Click **Install**, then **Agree**. It all downloads in the background: you don't need to wait, and the practice run works without it.

</details>

> [!IMPORTANT]
> **Only connect computers you control and trust.** Setup turns on remote login (SSH) on the other computer so your main one can control it, and AI working there may read and change files without asking you each time. [What changes on the other computer (Chinese)](hive/README.md#接入后另一台电脑会开放什么)

### 1. Send a message on your main computer

Open that Codex chat in Orca (can't find it? Click **+** in the top tab bar, then **Codex**, to open a new one), then send:

```text
Install HiveLAN, connect one computer, then walk me through a practice run: https://github.com/chenccc1001/HiveLAN
```

The first time, Codex needs a Tailscale key so it can create invitations. Open the [Tailscale keys page](https://login.tailscale.com/admin/settings/keys), find “API access tokens” and click “Generate access token”, leaving the other options at their defaults. Copy the key and paste it only into the window that pops up on your main computer,「请先点一下下面的框，再把刚生成的管理钥匙粘贴进去，不要发到聊天里。」(Click the box below first, then paste the new key into it, not into the chat).

Codex then asks whether the other computer is a Mac or a Windows PC. If you're asked for approval along the way, allow it.

When the invitation window opens:

- **Both are Macs signed in to the same Apple Account (Apple ID):** first go to the other Mac, press <kbd>⌘</kbd> + <kbd>Space</kbd>, search for `Terminal` and open it. Then come back, click「复制邀请」(Copy invitation), and paste it over there within two minutes.
- **Anything else:** click「复制邀请」(Copy invitation), then take it with you as shown in “The two computers can't share a clipboard” below.

The invitation works once, expires in an hour, and is only for your own computer.

**You're on track when you see the「复制邀请」window.**

<details>
<summary>The two computers can't share a clipboard</summary>

Once you've clicked「复制邀请」, the invitation is already copied. Paste it into a text file and carry it over on a USB drive (in TextEdit on a Mac, choose Format → Make Plain Text first), or use AirDrop between Macs. We haven't tested these yet. Keep it out of group chats and public places. On the other computer, open the file, select everything, copy it and paste it. Don't add any line breaks.

If the window has already closed, ask Codex to copy the invitation again. Do the same if nothing pastes between two Macs on the same Apple Account: you probably took longer than two minutes.

</details>

### 2. Paste one line on the other computer

**If it's a Mac:** press <kbd>⌘</kbd> + <kbd>Space</kbd>, search for `Terminal` and open it. Paste the invitation with <kbd>⌘</kbd> + <kbd>V</kbd>. It fills several lines, which is normal. If a “Paste Blocked” message appears, click **Paste Anyway**. Press <kbd>Return</kbd>. At「请输入这台 Mac 的开机密码：」(Enter this Mac's login password), type the password and press <kbd>Return</kbd>. Nothing shows up as you type. That's normal.

**If it's a Windows PC:** click Start, search for `PowerShell` and open Windows PowerShell. Paste the invitation with <kbd>Ctrl</kbd> + <kbd>V</kbd> (it fills several lines, which is normal), then press <kbd>Enter</kbd>. When Windows asks whether to allow this app to make changes to your device, click **Yes**. Don't just press <kbd>Enter</kbd>: **No** is selected by default. A second window opens and downloads about 250 MB, which can take over ten minutes on a slow connection. Leave both windows open.

**You're on track when it shows「准备好了」(Ready). Then go back to your main computer.**

<details>
<summary>Terminal asks you to turn on「远程登录」(Remote Login)</summary>

Open System Settings → General → Sharing and turn on Remote Login. Click the ⓘ next to it and allow your current account. Go back to the same Terminal window and press <kbd>Return</kbd>.

</details>

Seeing a different message? Send a photo of it to Codex on your main computer, or look it up in the [setup guide (Chinese)](hive/README.md#另一台粘贴一行).

### 3. Watch the first task start

Go back to your main computer and give it a few minutes. You'll usually click through two windows:「登录工蜂 Codex」(Sign in to worker Codex), then a small one in the top-right corner that asks you to click「连接」(Connect) in Orca. Both are explained below. If Codex says it's pausing, wait until the other computer shows「准备好了」, then tell it to continue.

Codex then opens a new chat called「main-蜂王」(main queen) and starts a practice task on its own: the worker looks at a practice folder and reports the filenames inside.

**You're on track when it says the first task succeeded.**

<details>
<summary>Your main computer shows「登录工蜂 Codex」(Sign in to worker Codex)</summary>

This only appears if the other computer isn't signed in to Codex yet.

1. Click「打开登录网页」(Open sign-in page). Sign in with your own ChatGPT account and confirm.
2. When the page says “Signed in to Codex”, you can close it. Codex carries on from there.

</details>

<details>
<summary>A small window in the top-right corner asks you to click「连接」(Connect)</summary>

This is the last click. It lets Orca use the computer you just connected. The window is in Chinese, but Orca can be in English:

1. Click the gear at the bottom left of Orca. If a menu opens, choose Settings.
2. Click Remote hosts on the left.
3. Scroll down to the row named hive-a and move your mouse over it. A Connect button appears on the right. Click it.

When the small window closes by itself, click Back to app at the top left. Codex tells you in the chat whether it connected, then does the rest.

</details>

<br>

## Everyday tasks

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/chat-demo-en-mobile-dark.svg?v=2" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/chat-demo-en-dark.svg?v=2" />
    <source media="(max-width: 600px)" srcset="docs/assets/chat-demo-en-mobile.svg?v=2" />
    <img src="docs/assets/chat-demo-en.svg?v=2" width="100%" alt="In main-蜂王, the queen sends worker a its first task and it reports back the card name. Then you ask for the tests, and the queen reports 3 tests failed." />
  </picture><br />
  <sub>Illustration. The real conversation happens in the「main-蜂王」chat in Orca.</sub>
</p>

Just say it in「main-蜂王」(your first worker is a, the second b; you don't have to name one, the queen can decide):

- “Run the project tests on worker a and tell me only what failed.”<br>→ The tests run on worker a's computer. The queen passes on only the failures.

- “Have worker a check the guide on my desktop two ways at once: one looks for typos, the other for confusing passages.”<br>→ The queen sends a copy over, both read it at the same time, and you get their notes combined.

- Just connected? Try this one first: “Ask worker a to split this two ways: one tells me the practice folder's name, the other counts its files.”<br>→ Worker a runs two Codex sessions at once, one job each. The queen checks both results and tells you together.

You can also pick the model and reasoning effort, for example “Ask worker a to use〈model〉with high reasoning effort.” To add one more, say “Connect another computer.”

**Files don't sync between your computers.** If a file is on your main computer, tell the queen where it is. It sends the worker a copy and brings the finished result back to your main computer's desktop. If the files are already on the worker and it's a Mac, keep them out of Desktop, Documents and Downloads, where macOS may hide them from the worker. A new folder in your home folder (in Finder, Go → Home) is the safest place. Any tools your tests need must already be installed on the worker.

**A sleeping computer can't take work.** For the first two hours after connecting, the worker won't fall asleep on its own; after that its own settings apply. To hand it work at any time, change its sleep setting. On a Mac, open System Settings → Energy (Battery → Options… on a laptop) and turn on “Prevent automatic sleeping when the display is off”. The screen still turns off. On a PC, open Settings → System, then Power (Power & battery on a laptop) on Windows 11 or Power & sleep on Windows 10, and set sleep to Never when plugged in.

<br>

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/how-it-works-en-mobile-dark.svg?v=1" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/how-it-works-en-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/how-it-works-en-mobile.svg?v=1" />
    <img src="docs/assets/how-it-works-en.svg?v=1" width="100%" alt="Orca hands out tasks, Tailscale builds the road, SSH opens the door, Codex does the work. A message from the Orca window on the main computer crosses the router, goes through a door opened with a key and reaches the worker bee on the other computer. The result comes back the same way." />
  </picture>
</p>

HiveLAN connects four existing tools, and each has one job:

- **Tailscale builds the road.** It lets your computers find each other across routers, and everything sent along that road is encrypted.
- **SSH opens the door.** SSH is remote login. Your main computer uses its own key to get into the other one, then installs Codex and the parts Orca needs there. HiveLAN opens the door in that direction only.
- **Orca hands out tasks.** It's the window you type in. Tasks go out from here, and results come back here.
- **Codex does the work.** It's the AI, and there's one on each computer. The one on your main computer listens to you and checks results; the one on the other computer does the job.

For the details, see the [design notes (Chinese)](docs/00-设计-v3.md).

<br>

## FAQ

<details>
<summary><b>Do I need multiple subscriptions?</b></summary>

No. HiveLAN is free and open source. Each worker uses the Codex account signed in on that computer, and computers on the same account share its usage limits.

</details>

<details>
<summary><b>What if I get stuck?</b></summary>

Tell Codex on your main computer which computer and step you're on. For example, “The other computer runs Windows, and it stopped while downloading.” Still stuck? [Fill in this short form](https://github.com/chenccc1001/HiveLAN/issues/new?template=stuck.yml); you'll need to sign in to GitHub. Anyone can read it, so first hide passwords, keys, invitations, codes and personal details.

</details>

<details>
<summary><b>I can't find「main-蜂王」any more</b></summary>

Closing its tab is harmless. Under Projects on the left of Orca there are two rows named「蜂群练习」. Click the lower one and a new Codex chat opens. Tell it what you want the worker to do, and it carries on. For work you sent out earlier, just ask how it's going.

</details>

<details>
<summary><b>How do I update?</b></summary>

Turn on your workers and make sure they're online. Then tell Codex on your main computer, “Update HiveLAN and my workers: <https://github.com/chenccc1001/HiveLAN>”. Connected workers stay connected. To switch main computers or uninstall, see the [setup guide (Chinese)](hive/README.md#更新换电脑和卸载).

</details>

<details>
<summary><b>How do I remove a computer?</b></summary>

Once tasks finish, say “Remove worker a” using your worker's name. Your project files stay in place. Remote login stays on, Codex stays signed in on that computer, and you need to delete its device entry in Tailscale yourself; see the [setup guide (Chinese)](hive/README.md#接入后另一台电脑会开放什么).

</details>

<br>

> For AI assistants: read [hive/SKILL.md](hive/SKILL.md) first and follow it from installation through opening the practice chat.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/footer-dark.svg?v=1" />
    <img src="docs/assets/footer-light.svg?v=1" width="100%" alt="" />
  </picture>
</p>

<p align="center"><a href="#start">Back to start</a> · <a href="hive/README.md">Setup guide (Chinese)</a> · <a href="docs/00-设计-v3.md">Design notes (Chinese)</a> · <a href="https://github.com/chenccc1001/HiveLAN/issues/new?template=stuck.yml">Report a problem</a></p>

<p align="center"><sub>HiveLAN is an independent open-source project, not affiliated with the products mentioned. Icons belong to their respective owners. Released under the <a href="LICENSE">MIT license</a>.</sub></p>
