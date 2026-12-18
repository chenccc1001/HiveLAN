<p align="center">
  <img src="docs/assets/hive-story-en.svg?v=1" width="100%" alt="Each honeycomb cell is a Mac. Connect the hive, add workers, dispatch tasks, crown the queen. More honey means a busier Mac." /><br />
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

- **Several Macs, one team**: Split the work across your Macs and get every result back in one chat.
- **Put an idle Mac to work**: Have an old Mac run the tests and report only the failures.
- **Lighten your main Mac**: Process large files right on another Mac, with no need to move them back.

Codex on your main Mac is the **queen**. It hands out tasks and checks results. Codex on every other Mac is a **worker** that reports back when it's done.

<br>

## Start

> [!NOTE]
> Beta. Setup and connection have been tested in a simulated environment; the full process on two real Macs is still untested. If you get stuck, tell Codex on your main Mac first, or [report an issue](https://github.com/chenccc1001/HiveLAN/issues). Codex will talk to you in Chinese during setup; the steps below translate what you'll see.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/start-steps-en-mobile-dark.svg?v=1" />
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/start-steps-en-dark.svg?v=1" />
    <source media="(max-width: 600px)" srcset="docs/assets/start-steps-en-mobile.svg?v=1" />
    <img src="docs/assets/start-steps-en.svg?v=1" width="100%" alt="Send a message on your main Mac, paste one line on the other Mac, then watch the first task start." />
  </picture>
</p>

**Before you start:**

- [ ] **Main Mac**: Install [Tailscale](https://tailscale.com/download/mac), sign in and connect. It's free for personal use and lets your Macs find each other, even behind different routers. The other Mac doesn't need it installed by hand.
- [ ] **Main Mac**: Download Orca ([Apple silicon](https://github.com/stablyai/orca/releases/latest/download/orca-macos-arm64.dmg) · [Intel](https://github.com/stablyai/orca/releases/latest/download/orca-macos-x64.dmg); Apple menu → About This Mac shows your chip), open the downloaded file, drag Orca to Applications, then open it from there. It's a free, open-source desktop app that runs several AI chats in one window.
- [ ] **Main Mac**: You can chat with Codex in Orca. On first launch, follow the guide: pick the chat interface, choose Codex as the default agent, and add a project (any empty folder works). If the chat says to install Codex, click Install; if it asks you to sign in, use your ChatGPT account. When a quick “hi” gets a reply, you're ready.
- [ ] **Other Mac**: Signed in as an administrator (System Settings → Users & Groups shows “Admin” under your name), and chatgpt.com opens in its browser.
- [ ] **Both Macs**: Online, and not allowed to sleep.

> [!IMPORTANT]
> **Only connect Macs you control and trust.** Setup turns on Remote Login on the other Mac, and your main Mac can then control it. AI working on that Mac may read and change files without asking you each time. [What the other Mac opens up](hive/README.md#接入后另一台-mac-会开放什么)

### 1. Send a message on your main Mac

Open that Codex chat in Orca. Can't find it? Click **+** in the tab bar at the top → Codex, and pick the chat (not the one marked “(CLI)”).

**Copy this message and send it to Codex on your main Mac:**

```text
Install HiveLAN, connect one computer, then walk me through a practice run: https://github.com/chenccc1001/HiveLAN
```

Codex asks you to approve a few actions, then opens an invitation dialog. Click 「复制邀请」 (Copy invitation) and go to the other Mac. If both Macs use the same Apple ID, you can paste there directly; if not, see “⌘ + V pastes nothing” in step 2.

It works once and expires in an hour. Use it only on your own Mac; don't send it to anyone else.

**You're on track when you see the 「复制邀请」 dialog.**

<details>
<summary>The chat asks for a 「管理钥匙」 (management key)</summary>

This only appears when your main Mac has no working key. Open the [Tailscale keys page](https://login.tailscale.com/admin/settings/keys), find “API access tokens” and click “Generate access token”, leaving the other options at their defaults. Paste the key only into the dialog on your main Mac. Keep it out of chat.

</details>

### 2. Paste one line on the other Mac

On the other Mac, press <kbd>⌘</kbd> + <kbd>Space</kbd> and open Terminal. Paste the invitation with <kbd>⌘</kbd> + <kbd>V</kbd>, then press <kbd>Return</kbd>.

Enter this Mac's login password when asked. Nothing appears as you type. That's normal: type it anyway and press <kbd>Return</kbd>. A wrong password shows 「密码不对，请再试一次。」 (Wrong password, try again.); just type it again.

**You're on track when Terminal shows 「准备好了」 (Ready). Then go back to your main Mac.**

<details>
<summary><kbd>⌘</kbd> + <kbd>V</kbd> pastes nothing</summary>

This often happens when the two Macs use different Apple IDs. The chat on your main Mac also shows the full invitation line. Transfer that whole line to this Mac privately, for example as a plain-text file via AirDrop or a USB drive (these ways are not yet tested). Don't post it in group chats or anywhere public. Then copy the whole line and paste it into Terminal.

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
<summary>The chat on your main Mac says 「我先暂停等候」 (Pausing to wait)</summary>

Wait until Terminal on the other Mac shows 「准备好了」, then reply 「继续」 (Continue) in the original chat. If you don't see this message, there's no need to reply. Codex keeps waiting on its own.

</details>

### 3. Watch the first task start

Back on your main Mac, confirm Orca's permissions and the first connection when prompted. Codex opens a new chat called 「main-蜂王」 and starts a practice task automatically: the worker looks at a practice folder and reports the filenames inside. The practice run counts toward the Codex usage limits of the account on the worker Mac.

**You're on track when you see 「第一次派活成功」 (First task done).**

<details>
<summary>Your main Mac shows 「登录工蜂 Codex」 (Sign in to worker Codex)</summary>

This only appears if the other Mac isn't signed in to Codex yet.

1. In [ChatGPT security settings](https://chatgpt.com/settings/security), turn on 「设备代码登录」 (device code login) under 「应用安全」 (app security). Skip this if it's already on.
2. In the dialog, click 「获取验证码」 (Get code), then 「复制并打开授权页」 (Copy and open authorization page). Paste the code on the page with <kbd>⌘</kbd> + <kbd>V</kbd>. Confirm only a sign-in you started yourself.

</details>

<details>
<summary>Codex asks you to give Orca Computer Use a permission</summary>

Codex needs it to fill in the worker's connection details in Orca for you. Open System Settings → Privacy & Security, go to the item Codex names (Accessibility, or Screen & System Audio Recording — called Screen Recording on older macOS), and turn it on for Orca Computer Use. If you'd rather not, Codex will walk you through filling them in by hand.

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
  <sub>Illustration. The real conversation happens in the 「main-蜂王」 chat in Orca.</sub>
</p>

**Project files don't sync automatically.** Before running tests or checking a guide, make sure the worker Mac has your project files and tools.

Just say it in 「main-蜂王」. Your first worker is called a, the next one b. Swap in your own names if they differ.

- “Ask worker a to split this two ways: one tells me the practice folder's name, the other counts its files.”<br>→ Worker a runs two Codex sessions at once, one job each. The queen checks both results and tells you together.

- “Run the project tests on worker a and tell me only what failed.”<br>→ The tests run on worker a's Mac. The queen passes on only the failures.

- “Have worker a check the guide two ways at once: one looks for typos, the other for confusing passages.”<br>→ Both read the same guide at the same time. The queen combines their notes for you.

You can also pick the model and reasoning effort for each task, for example “Ask worker a to use 〈model〉 with high reasoning effort.” Not sure which to pick? Let the queen choose. To add a Mac, say “Connect another Mac.”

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
<summary><b>How do I remove a Mac?</b></summary>

Once tasks finish, say “Remove worker a” using your worker's name. Your project files stay in place. Remote Login stays on, and you need to remove the device entries in Orca and Tailscale yourself; see the [setup guide (Chinese)](hive/README.md#接入后另一台-mac-会开放什么).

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
