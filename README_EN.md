<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hive-story-en-dark.svg?v=2" />
    <img src="docs/assets/hive-story-en.svg?v=2" width="100%" alt="Each honeycomb cell is a Mac. Connect the hive, add workers, dispatch tasks, crown the queen. More honey means a busier Mac." />
  </picture><br />
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=2" />
    <img src="docs/assets/wordmark-light.svg?v=2" width="360" alt="HiveLAN" />
  </picture>
</p>

<h3 align="center">One chat for all your Macs</h3>

<p align="center"><sub>Under the hood: Tailscale + SSH bring your other Mac into Orca, and Codex on your main Mac sends it work.</sub></p>

<p align="center">
  <a href="#start"><img src="docs/assets/btn-start-en.svg?v=1" height="52" alt="Connect another Mac" /></a>
  <a href="#everyday-tasks"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/btn-more-en-dark.svg?v=1" /><img src="docs/assets/btn-more-en.svg?v=1" height="52" alt="See what it can do" /></picture></a>
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=beta&labelColor=3a4158&color=eda94a&style=flat-square" /><img alt="Beta release" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=beta&labelColor=1d2233&color=eda94a&style=flat-square" /></picture></a>
  <picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/platform-macOS-f3e6cc?labelColor=3a4158&style=flat-square&logo=apple&logoColor=white" /><img alt="Platform: macOS" src="https://img.shields.io/badge/platform-macOS-f3e6cc?labelColor=1d2233&style=flat-square&logo=apple&logoColor=white" /></picture>
  <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/license-MIT-f3e6cc?labelColor=3a4158&style=flat-square" /><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-f3e6cc?labelColor=1d2233&style=flat-square" /></picture></a>
  &nbsp;<sup><a href="README.md">中文</a></sup>
</p>

<br>

## Who is it for?

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/who-for-en-mobile-dark.svg?v=1" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/who-for-en-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/who-for-en-mobile.svg?v=1" />
    <img src="docs/assets/who-for-en.svg?v=1" width="100%" alt="Split work across Macs, give an idle laptop a job, or take some load off your main Mac." />
  </picture><br />
  <sub>HiveLAN works only with Codex on macOS for now. Other AI icons in the picture are illustrative.</sub>
</p>

- Split the work across your Macs and get every result back in one chat.
- Have an idle old Mac run the tests and report only the failures.
- Process large files right on another Mac, with no need to move them back.

Codex on your main Mac is the **queen**. It hands out tasks and checks results. Codex on every other Mac is a **worker** that reports back when it's done.

<p align="center">
  <a href="https://chenccc1001.github.io/HiveLAN/hivelan-intro-en.mp4"><img src="docs/assets/video-cover-en.png?v=1" width="640" alt="Watch the intro: an old 8GB Mac puts two Mac minis to work, one rendering video and one running tests, and the results come back to the same chat." /></a><br />
  <sub><a href="https://chenccc1001.github.io/HiveLAN/hivelan-intro-en.mp4">Watch the 25-second intro</a></sub>
</p>

<br>

## Start

> [!NOTE]
> Beta: the whole flow passes automated runs on temporary Macs, with stand-ins for the AI and the Tailscale account. Not yet tested on two real Macs. Codex speaks Chinese during setup; the steps below translate what you'll see.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/start-steps-en-mobile-dark.svg?v=2" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/start-steps-en-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/start-steps-en-mobile.svg?v=2" />
    <img src="docs/assets/start-steps-en.svg?v=1" width="100%" alt="Send a message on your main Mac, paste one line on the other Mac, then watch the first task start." />
  </picture>
</p>

**Before you start:**

- [ ] On your main Mac, install [Tailscale](https://tailscale.com/download/mac), sign in and connect. It's free for personal use and lets your Macs find each other across routers. You don't need to install it on the other Mac.
- [ ] On your main Mac, install Orca ([Apple silicon](https://github.com/stablyai/orca/releases/latest/download/orca-macos-arm64.dmg) · [Intel](https://github.com/stablyai/orca/releases/latest/download/orca-macos-x64.dmg); Apple menu → About This Mac shows your chip): open the download, drag Orca to Applications, then open it. It's a free, open-source app that runs several AI chats in one window.
- [ ] Open Orca for the first time: pick the chat interface, choose Codex as the default agent, and continue through the other pages. Then click the button to install Codex, click **Sign in**, and sign in with your ChatGPT account on the page that opens. If Codex won't install, see the [setup guide (Chinese)](hive/README.md#主力电脑发一句话).
- [ ] Back in Orca, click the **Codex Chat** tab at the top, say “hi” to Codex and get a reply.
- [ ] Both Macs run macOS 13.5 or later (About This Mac shows this too) and are online. If one is a laptop, plug it in and keep the lid open. The other Mac is signed in as an administrator (System Settings → Users & Groups shows “Admin” under your name), and chatgpt.com opens in its browser.
- [ ] If the other Mac goes online through a proxy app, turn on the app's TUN mode (also called enhanced mode). With only the system proxy on, web pages open but the worker's Codex can't connect.

> [!IMPORTANT]
> **Only connect Macs you control and trust.** Setup turns on Remote Login on the other Mac so your main Mac can control it, and AI working there may read and change files without asking you each time. [What the other Mac opens up (Chinese)](hive/README.md#接入后另一台-mac-会开放什么)

### 1. Send a message on your main Mac

Open that Codex chat in Orca (can't find it? Click **+** in the top tab bar → Codex and pick the chat, not the one marked “(CLI)”), then send:

```text
Install HiveLAN, connect one computer, then walk me through a practice run: https://github.com/chenccc1001/HiveLAN
```

If Codex asks for approval, allow it. When the invitation dialog opens, click「复制邀请」(Copy invitation) and go to the other Mac; if both Macs use the same Apple ID, you can paste there directly. The invitation works once, expires in an hour, and is only for your own Mac.

**You're on track when you see the「复制邀请」dialog.**

<details>
<summary>The chat asks for a「管理钥匙」(management key)</summary>

This only appears when your main Mac has no working key. Open the [Tailscale keys page](https://login.tailscale.com/admin/settings/keys), find “API access tokens” and click “Generate access token”, leaving the other options at their defaults. Paste the key only into the dialog on your main Mac. Keep it out of chat.

</details>

### 2. Paste one line on the other Mac

On the other Mac, press <kbd>⌘</kbd> + <kbd>Space</kbd> and open Terminal. Paste the invitation with <kbd>⌘</kbd> + <kbd>V</kbd>, then press <kbd>Return</kbd>.

Enter this Mac's login password when asked. Nothing appears as you type. That's normal: type it anyway and press <kbd>Return</kbd>.

**You're on track when Terminal shows「准备好了」(Ready). Then go back to your main Mac.**

<details>
<summary>Nothing pastes</summary>

This often happens when the two Macs use different Apple IDs. The chat on your main Mac also shows the full invitation line. Transfer that whole line to this Mac privately, for example as a plain-text file via AirDrop or a USB drive (these ways are not yet tested). Don't post it in group chats or anywhere public. Then copy the whole line and paste it into Terminal.

</details>

<details>
<summary>Terminal asks you to turn on「远程登录」(Remote Login)</summary>

Open System Settings → General → Sharing and turn on Remote Login. Click the ⓘ next to it and allow your current account. Go back to the same Terminal window and press <kbd>Return</kbd>.

</details>

Seeing a different message? See the [setup guide (Chinese)](hive/README.md#另一台粘贴一行).

### 3. Watch the first task start

Go back to your main Mac. The first time, Codex asks you to turn on one permission in System Settings; do that, then tell it you're done. It opens a new chat called「main-蜂王」and starts a practice task automatically: the worker looks at a practice folder and reports the filenames inside.

**You're on track when you see「第一次派活成功」(First task done).**

<details>
<summary>Your main Mac shows「登录工蜂 Codex」(Sign in to worker Codex)</summary>

This only appears if the other Mac isn't signed in to Codex yet.

1. In [ChatGPT security settings](https://chatgpt.com/settings/security), turn on「设备代码登录」(device code login) under「应用安全」(app security). Skip this if it's already on.
2. In the dialog, click「获取验证码」(Get code), then「复制并打开授权页」(Copy and open authorization page). Paste the code on the page with <kbd>⌘</kbd> + <kbd>V</kbd>. Confirm only a sign-in you started yourself.

</details>

<details>
<summary>Codex asks you to give Orca Computer Use a permission</summary>

Codex needs it to fill in the worker's connection details in Orca for you. System Settings opens at the Accessibility page by itself. Turn on the switch next to Orca Computer Use, not the plain Orca above it. If it asks for a password, use this Mac's login password. Then go back to the chat and say it's done.

If you'd rather not, tell Codex you want to fill them in yourself. A small window will guide you through it step by step.

</details>

<details>
<summary>A window offers to install the “command line developer tools”</summary>

This can appear on either Mac if it's brand new. It's Apple's own prompt, because Orca uses one of these tools. Click **Install**, then **Agree**. Everything downloads in the background: you don't need to wait, and the practice run works without it.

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

**Project files don't sync automatically.** Before running tests or checking a guide, make sure the worker Mac has your project files and tools. Keep the files out of Desktop, Documents and Downloads, where macOS may hide them from the worker. A new folder in your home folder (in Finder, Go → Home) is the safest place.

**A sleeping Mac can't take work.** For the first two hours after connecting, the worker Mac won't fall asleep on its own; after that its own settings apply. To hand it work at any time, open System Settings → Energy on that Mac (Battery → Options… on a laptop) and turn on “Prevent automatic sleeping when the display is off”. The display still turns off.

Just say it in「main-蜂王」(your first worker is a, the second b):

- “Ask worker a to split this two ways: one tells me the practice folder's name, the other counts its files.”<br>→ Worker a runs two Codex sessions at once, one job each. The queen checks both results and tells you together.

- “Run the project tests on worker a and tell me only what failed.”<br>→ The tests run on worker a's Mac. The queen passes on only the failures.

- “Have worker a check the guide two ways at once: one looks for typos, the other for confusing passages.”<br>→ Both read the same guide at the same time. The queen combines their notes for you.

You can also pick the model and reasoning effort, for example “Ask worker a to use〈model〉with high reasoning effort.” To add a Mac, say “Connect another Mac.”

<br>

## FAQ

<details>
<summary><b>Do I need multiple subscriptions?</b></summary>

No. HiveLAN is free and open source. Each worker uses the Codex account signed in on that Mac, and Macs on the same account share its usage limits.

</details>

<details>
<summary><b>What if I get stuck?</b></summary>

Tell Codex on your main Mac which Mac and step you're on. For example, “I'm stuck enabling Remote Login on the other Mac.” Hide passwords, keys, invitations, codes and personal details before [reporting an issue](https://github.com/chenccc1001/HiveLAN/issues).

</details>

<details>
<summary><b>I can't find「main-蜂王」any more</b></summary>

Closing its tab is harmless. Under Projects on the left of Orca there are two rows named「蜂群练习」. Click the lower one and a new Codex chat opens. Tell it what you want the worker to do, and it carries on.

</details>

<details>
<summary><b>How do I remove a Mac?</b></summary>

Once tasks finish, say “Remove worker a” using your worker's name. Your project files stay in place. Remote Login stays on, Codex stays signed in on that Mac, and you need to delete its device entry in Tailscale yourself; see the [setup guide (Chinese)](hive/README.md#接入后另一台-mac-会开放什么).

</details>

<br>

> For AI assistants: read [hive/SKILL.md](hive/SKILL.md) first and follow it from installation through opening the practice chat.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/footer-dark.svg?v=1" />
    <img src="docs/assets/footer-light.svg?v=1" width="100%" alt="" />
  </picture>
</p>

<p align="center"><a href="#start">Back to start</a> · <a href="hive/README.md">Setup guide (Chinese)</a> · <a href="docs/00-设计-v3.md">Design notes (Chinese)</a> · <a href="https://github.com/chenccc1001/HiveLAN/issues">Report an issue</a></p>

<p align="center"><sub>HiveLAN is an independent open-source project, not affiliated with the products mentioned. Icons belong to their respective owners. Released under the <a href="LICENSE">MIT license</a>.</sub></p>
