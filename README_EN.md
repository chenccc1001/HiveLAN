<p align="center">
  <img src="docs/assets/hive-story-en.svg?v=1" width="100%" alt="Each honeycomb cell is a Mac. Connect the hive, add workers, dispatch tasks, crown the queen. More honey means a busier Mac." /><br />
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=1" />
    <img src="docs/assets/wordmark-light.svg?v=1" width="360" alt="HiveLAN" />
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

- **Several Macs, one team**: Split the work across your Macs and get every result back in one chat.
- **Put an idle Mac to work**: Have an old Mac run the tests and report only the failures.
- **Lighten your main Mac**: Hand large files to another Mac and keep the output there.

Codex on your main Mac is the **queen**. It hands out tasks and checks results. Codex on each other Mac is a **worker** that reports back when it's done.

<br>

## Start

> [!NOTE]
> Beta. Setup and connection have been tested in a simulated environment; the full process on two real Macs is still untested. If you get stuck, tell Codex on your main Mac first, or [report an issue](https://github.com/chenccc1001/HiveLAN/issues). Setup prompts are in Chinese; the steps below translate what you'll see.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/start-steps-en-mobile-dark.svg?v=1" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/start-steps-en-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/start-steps-en-mobile.svg?v=1" />
    <img src="docs/assets/start-steps-en.svg?v=1" width="100%" alt="Send a message on your main Mac, paste one line on the other Mac, then watch the first task start." />
  </picture>
</p>

Three steps: send a message on your main Mac, paste one line on the other Mac, then come back to watch the first task.

**Before you start:**

- [ ] **Main Mac**: Install [Tailscale](https://tailscale.com/download/mac), sign in and connect. It's free for personal use and lets your Macs find each other, even behind different routers. The other Mac doesn't need it installed by hand.
- [ ] **Main Mac**: Move the latest [Orca](https://github.com/stablyai/orca) to Applications and open it from there. It's a free, open-source desktop app that runs several AI chats in one window.
- [ ] **Other Mac**: Sign in as an administrator, and make sure it can reach OpenAI.
- [ ] **Both Macs**: Stay online and awake. Don't let them sleep.

> [!IMPORTANT]
> **Only connect Macs you control and trust.** Setup turns on Remote Login on the other Mac so your main Mac can control it. AI may read and change files there without asking each time. [What the other Mac opens up](hive/README.md#接入后另一台-mac-会开放什么)

### 1. Send a message on your main Mac

Open a local Codex chat in Orca.

**Copy this message and send it to Codex on your main Mac:**

```text
Install HiveLAN, connect one computer, then walk me through a practice run: https://github.com/chenccc1001/HiveLAN
```

Codex asks you to approve a few actions, then opens an invitation dialog. Click 「复制邀请」 (Copy invitation) and go to the other Mac. The invitation works once, expires in an hour, and is not for sharing.

**You're on track when you see the 「复制邀请」 dialog.**

<details>
<summary>The chat says 「主力机需要一把管理钥匙」 (your main Mac needs a management key)</summary>

This only appears when your main Mac has no working key. Open the [Tailscale keys page](https://login.tailscale.com/admin/settings/keys), find “API access tokens” and click “Generate access token”. Paste the key only into the dialog on your main Mac. Keep it out of chat.

</details>

### 2. Paste one line on the other Mac

On the other Mac, press <kbd>⌘</kbd> + <kbd>Space</kbd> and open Terminal. Paste the invitation with <kbd>⌘</kbd> + <kbd>V</kbd>, then press <kbd>Return</kbd>. Enter this Mac's login password when asked, then check progress on your main Mac.

**You're on track when you see 「准备好了」 (Ready).**

<details>
<summary><kbd>⌘</kbd> + <kbd>V</kbd> pastes nothing</summary>

If the two Macs can't share a clipboard, the chat on your main Mac also shows the full invitation line. Privately transfer that whole line to this Mac and paste it into Terminal.

</details>

<details>
<summary>Nothing appears as you type the password</summary>

That's normal. Type it anyway and press <kbd>Return</kbd>. A wrong password shows 「密码不对，请再试一次。」 (Wrong password, try again.)

</details>

<details>
<summary>Terminal asks you to turn on 「远程登录」 (Remote Login)</summary>

Open System Settings → General → Sharing and turn on Remote Login. Click the ⓘ next to it and allow your current account. Go back to the same Terminal window and press <kbd>Return</kbd>.

</details>

<details>
<summary>Terminal says 「这台电脑已装了 Tailscale」 (Tailscale is already installed)</summary>

Setup stops here and won't install anything further. Go back to your main Mac and tell Codex.

</details>

<details>
<summary>The chat on your main Mac says 「我先暂停等候」 (I've paused waiting)</summary>

Wait until Terminal on the other Mac shows 「准备好了」, then reply 「继续」 (Continue) in the original chat. If you don't see this message, there's no need to reply. Codex keeps waiting on its own.

</details>

### 3. Watch the first task start

Back on your main Mac, confirm Orca's permissions and the first connection when prompted. Codex opens a new chat called 「main-蜂王」 and starts a practice task automatically: the worker looks at a practice folder and reports the filenames inside. The practice uses the Codex allowance on the worker Mac.

**You're on track when you see 「第一次派活成功」 (First task successful).**

<details>
<summary>Your main Mac shows 「登录工蜂 Codex」 (Sign in to worker Codex)</summary>

This only appears if the other Mac isn't signed in to Codex yet.

1. In [ChatGPT security settings](https://chatgpt.com/settings/security), turn on 「设备代码登录」 (device code login) under 「应用安全」 (app security). Skip this if it's already on.
2. In the dialog, click 「获取验证码」 (Get code), then 「复制并打开授权页」 (Copy and open authorization page). Paste the code on the page with <kbd>⌘</kbd> + <kbd>V</kbd>. Confirm only a sign-in you started yourself.

</details>

<br>

## Everyday tasks

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/chat-demo-en-mobile-dark.svg?v=1" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/chat-demo-en-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/chat-demo-en-mobile.svg?v=1" />
    <img src="docs/assets/chat-demo-en.svg?v=1" width="100%" alt="In main-蜂王, the queen sends worker a its first task and it reports back the card name. Then you ask for the tests, and the queen reports 3 failures." />
  </picture><br />
  <sub>Illustration. The real conversation happens in the 「main-蜂王」 chat in Orca.</sub>
</p>

**Project files don't sync automatically.** Before running tests or checking a guide, make sure the worker Mac has your project files and tools.

Replace “a” below with your worker's name.

| Say in 「main-蜂王」 | What happens |
|---|---|
| “Ask worker a to split this two ways: one tells me the practice folder's name, the other counts its files.” | Worker a runs two Codex sessions at once, one job each. The queen checks both results and tells you together. |
| “Run the project tests on worker a and tell me only what failed.” | The tests run on worker a's Mac. The queen passes on only the failures. |
| “Have worker a check the guide two ways at once: one looks for typos, the other for confusing passages.” | Both read the same guide at the same time. The queen combines their notes for you. |

You can specify the model and how hard it should think. To add a Mac, say “Connect another Mac.”

<br>

## FAQ

<details>
<summary><b>Do I need multiple subscriptions?</b></summary>

No. HiveLAN is free. Workers use the Codex account signed in on their Mac. Macs using the same account share its limits.

</details>

<details>
<summary><b>What if I get stuck?</b></summary>

Tell Codex on your main Mac which Mac and step you're on. For example, “I'm stuck enabling Remote Login on the other Mac.” Hide passwords, keys, invitations, codes and personal details before [reporting an issue](https://github.com/chenccc1001/HiveLAN/issues).

</details>

<details>
<summary><b>How do I remove a Mac?</b></summary>

Once tasks finish, say “Remove worker a” using your worker's name. Your files stay in place. Remove the device entries in Orca and Tailscale separately.

</details>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/footer-dark.svg?v=1" />
    <img src="docs/assets/footer-light.svg?v=1" width="100%" alt="" />
  </picture>
</p>

[Back to start](#start) · [Setup guide (Chinese)](hive/README.md) · [Design notes (Chinese)](docs/00-设计-v3.md) · [Report an issue](https://github.com/chenccc1001/HiveLAN/issues)

> For AI assistants: read [hive/SKILL.md](hive/SKILL.md) first and follow it from installation through opening the practice chat.

<sub>HiveLAN is independent of the products mentioned. Icons belong to their owners. <a href="LICENSE">MIT license</a>.</sub>
