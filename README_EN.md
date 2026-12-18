<p align="center">
  <img src="docs/assets/hive-story.svg?v=5" width="100%" alt="Each honeycomb cell is a Mac. The queen assigns work to the workers. More honey means a busier Mac." />
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wordmark-dark.svg?v=1" />
    <img src="docs/assets/wordmark-light.svg?v=1" width="360" alt="HiveLAN" />
  </picture>
</p>

<h3 align="center">Give instructions on one Mac. Put several to work.</h3>

<p align="center">
  <a href="#start"><b>Connect your first Mac</b></a> · <a href="#everyday-tasks">See what you can do</a> · <a href="README.md">中文</a>
</p>

<p align="center">
  <a href="https://github.com/chenccc1001/HiveLAN/releases"><img alt="Beta release" src="https://img.shields.io/github/v/release/chenccc1001/HiveLAN?filter=hive-*&label=beta&color=eda94a&style=flat-square" /></a>
  <img alt="macOS" src="https://img.shields.io/badge/macOS-1d2233?style=flat-square&logo=apple&logoColor=white" />
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-1d2233?style=flat-square" /></a>
</p>

## Who is it for?

<p align="center">
  <img src="docs/assets/who-for.svg?v=1" width="100%" alt="Split work across Macs, give an idle laptop a job, or take some load off your main Mac." />
</p>

- **Several Macs and subscriptions?** Assign work in one chat and see results there.
- **Idle Mac?** Let it run tests and list failures.
- **Heavy disk use?** Keep large jobs and their output on another Mac.

The **queen** is Codex on your main Mac. It assigns work and checks results.<br />
**Workers** are Codex assistants on your other Macs.

Only Codex on macOS is supported. Other AI icons are illustrative. Setup is in Chinese.

## Start

- [ ] Keep both Macs awake. The other Mac needs an administrator account and access to OpenAI.
- [ ] Install [Tailscale](https://tailscale.com/download/mac) on your main Mac only. Sign in and connect.
- [ ] Move the latest [Orca](https://github.com/stablyai/orca) to Applications on your main Mac and open it there.

> **Only connect Macs you control and trust.** Setup turns on Remote Login so your main Mac can control the other Mac. AI can read and change files there without asking each time. [Permissions](docs/03-安全待办.md)

<p align="center">
  <img src="docs/assets/start-steps.svg?v=1" width="100%" alt="Send a message on your main Mac, paste the invitation on the other Mac, then return to watch the first task." />
</p>

Send this in a local Codex chat in Orca on your main Mac.

```text
Install HiveLAN, connect one computer, then walk me through a practice run: https://github.com/chenccc1001/HiveLAN
```

**1. Main Mac** — Review the prompts. Paste any Tailscale management key only in the dialog. Click 「复制邀请」 (Copy invitation). The private, single-use invitation expires in an hour.

**2. Other Mac** — Press ⌘ + Space, open Terminal, paste the invitation with ⌘ + V and press Return. If prompted, enter this Mac’s login password and press Return. Your password won’t appear as you type.

At 「准备好了」 (Ready), return to your main Mac. Codex waits automatically. Send 「继续」 (Continue) in the original chat only if it paused.

**3. Main Mac** — If asked to sign in, enable 「设备代码登录」 (device code login) under 「应用安全」 in [ChatGPT security settings](https://chatgpt.com/settings/security). Click 「获取验证码」 (Get code), then 「复制并打开授权页」 (Copy and open authorization page). Paste the code there. Confirm only your own sign-in.

Approve Orca’s connection prompts. The new 「main-蜂王」 chat asks a worker to find a card. **Success means the queen verified an exact match for the filename.**

> For AI assistants: read [hive/SKILL.md](hive/SKILL.md) first and follow it from installation through opening the practice chat.

## Everyday tasks

<p align="center">
  <img src="docs/assets/chat-demo.svg?v=1" width="100%" alt="In main-蜂王, the queen checks the card name sent back by the worker. You can now give the next task in the same chat." />
</p>

Use your worker’s name in 「main-蜂王」.

- “Ask worker a to count the files in the practice folder.”
- “Run the tests on worker a and list any failures.”
- “Have two assistants on worker a check the guide for typos and confusing passages.”

Say “Connect another Mac” to add one.

## FAQ

<details>
<summary><b>Do I need multiple subscriptions?</b></summary>

No. HiveLAN is free. Tasks use the worker’s Codex account. Macs on the same account share its limits.

</details>

<details>
<summary><b>What if I can’t paste across Macs?</b></summary>

Privately transfer the full invitation line from your chat to the other Mac, then paste it into Terminal.

</details>

<details>
<summary><b>Do project files sync?</b></summary>

No. HiveLAN sets up practice folders. Supply your own project files and tools on each worker.

</details>

<details>
<summary><b>Can workers sign in to each other?</b></summary>

Workers share a Tailscale network. HiveLAN provides no keys for mutual login. Old permissions may still apply.

</details>

<details>
<summary><b>Stuck?</b></summary>

Tell Codex which step failed. Remove private details and credentials before [reporting an issue](https://github.com/chenccc1001/HiveLAN/issues).

</details>

<details>
<summary><b>How do I remove a Mac?</b></summary>

After tasks finish, tell Codex which Mac to remove. Project files stay in place. Remove Orca and Tailscale entries separately.

</details>

---

[Back to start](#start) · [Detailed steps](hive/README.md) · [Design](docs/00-设计-v3.md) · [Report an issue](https://github.com/chenccc1001/HiveLAN/issues)

<sub>Beta. The full process on two physical Macs is still untested. HiveLAN is independent of the products mentioned. Icons belong to their owners. <a href="LICENSE">MIT license</a>.</sub>
