<p align="center">
  <img src="docs/assets/hive-story.svg?v=5" width="100%" alt="Each honeycomb cell is a Mac. The queen assigns work to the workers. More honey means a busier Mac." /><br />
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=1" />
    <img src="docs/assets/wordmark-light.svg?v=1" width="360" alt="HiveLAN" />
  </picture><br />
  <strong>One chat for all your Macs</strong><br />
  <a href="#start"><b>Connect a Mac</b></a> · <a href="#everyday-tasks">Examples</a> · <a href="README.md">中文</a>
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><img alt="Beta release" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=beta&color=eda94a&style=flat-square" /></a>
  <img alt="macOS" src="https://img.shields.io/badge/macOS-1d2233?style=flat-square&logo=apple&logoColor=white" />
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-1d2233?style=flat-square" /></a>
</p>

## Who is it for?

HiveLAN works only with Codex on macOS. Other AI icons are illustrative.

<p align="center">
  <img src="docs/assets/who-for.svg?v=2" width="100%" alt="Split work across Macs, give an idle laptop a job, or take some load off your main Mac." />
</p>

- **Several Macs?** Split the work and get results in one chat.
- **A spare Mac?** Have it run tests and report failures.
- **Short on disk space?** Process large files on another Mac and keep the output there.

Codex on your main Mac is the **queen**. It assigns tasks and checks results. Codex on each other Mac is a **worker** that reports back.

## Start

Setup prompts and illustrations are in Chinese. The steps below translate the buttons and messages you’ll see.

- **Both Macs** need to stay awake and online.
- **On the other Mac**, sign in as an administrator and check that you can reach OpenAI. If Tailscale is already installed, setup will stop, so tell Codex on your main Mac before pasting anything.
- **On your main Mac**, install [Tailscale](https://tailscale.com/download/mac), sign in and connect. Move the latest [Orca](https://github.com/stablyai/orca) to Applications and open it there.

> **Only connect Macs you control and trust.** Setup turns on Remote Login so your main Mac can control the other Mac. AI can read and change files there without asking each time. [Permissions](docs/03-安全待办.md)

<p align="center">
  <img src="docs/assets/start-steps.svg?v=3" width="100%" alt="Send a message on your main Mac, paste the invitation on the other Mac, then return to watch the first task." />
</p>

### 1. Send a message on your main Mac

Open a local Codex chat in Orca. Copy the message below using the button at the top right and send it in the chat.

```text
Install HiveLAN, connect one computer, then walk me through a practice run: https://github.com/chenccc1001/HiveLAN
```

Stay at your main Mac to review the prompts. If asked for a Tailscale management key, paste it only into the dialog. Keep it out of chat.

Click 「复制邀请」 (Copy invitation). The invitation works once and expires one hour after it was first created. Keep it private.

### 2. Paste one line on the other Mac

Press ⌘ + Space and open Terminal. Paste the invitation with ⌘ + V and press Return. If nothing appears, privately transfer the full invitation line from the chat on your main Mac.

If prompted, enter this Mac’s login password and press Return. Nothing appears as you type. If asked to enable 「远程登录」 (Remote Login), open System Settings → General → Sharing, enable it and allow your account under ⓘ. Return to Terminal and press Return.

When you see 「准备好了」 (Ready), check progress on your main Mac. Reply 「继续」 (Continue) in the original chat only if it says 「我先暂停等候」 (I’ve paused waiting).

### 3. Watch the first task start

Return to your main Mac. **Only if asked to sign in**, follow these steps.

1. In [ChatGPT security settings](https://chatgpt.com/settings/security), turn on 「设备代码登录」 (device code login) under 「应用安全」 (app security). Skip this if it’s already on.
2. Click 「获取验证码」 (Get code), then 「复制并打开授权页」 (Copy and open authorization page). Paste the code into the page. Confirm only your own sign-in.

Review Orca’s permissions and confirm the first connection. The new 「main-蜂王」 chat starts the practice task automatically using the worker’s Codex allowance. The worker lists filenames only. The queen reports **「第一次派活成功」 (First task successful)** only if the filename matches the example card’s name exactly.

## Everyday tasks

<p align="center">
  <img src="docs/assets/chat-demo.svg?v=3" width="100%" alt="In main-蜂王, the queen checks the card name sent back by the worker. You can now give the next task in the same chat." />
</p>

**Project files don’t sync automatically.** Before running tests or checking a guide, make sure the worker Mac has your project files and tools.

Try these in 「main-蜂王」. Replace “a” with your worker’s name.

- “Ask worker a to use two assistants. Have one report the practice folder’s name and the other count its files.”
- “Run the project tests on worker a and list only the failures.”
- “Have two assistants on worker a check the guide for typos and confusing passages.”

You can specify the model and reasoning effort. To add a Mac, say “Connect another Mac.”

## FAQ

<details>
<summary><b>Do I need multiple subscriptions?</b></summary>

No. HiveLAN is free. Workers use the Codex account signed in on their Mac. Macs using the same account share its limits.

</details>

<details>
<summary><b>What if I get stuck?</b></summary>

Tell Codex on your main Mac which Mac and step you’re on. For example, “I’m stuck enabling Remote Login on the other Mac.” Hide passwords, keys, invitations, codes and personal details before [reporting an issue](https://github.com/chenccc1001/HiveLAN/issues).

</details>

<details>
<summary><b>How do I remove a Mac?</b></summary>

Once tasks finish, say “Remove worker a” using your worker’s name. Your files stay in place. Remove the device entries in Orca and Tailscale separately.

</details>

---

[Back to start](#start) · [Setup guide (Chinese)](hive/README.md) · [Design notes (Chinese)](docs/00-设计-v3.md) · [Report an issue](https://github.com/chenccc1001/HiveLAN/issues)

> For AI assistants: read [hive/SKILL.md](hive/SKILL.md) first and follow it from installation through opening the practice chat.

<sub>Beta. The full process on two physical Macs is still untested. HiveLAN is independent of the products mentioned. Icons belong to their owners. <a href="LICENSE">MIT license</a>.</sub>
