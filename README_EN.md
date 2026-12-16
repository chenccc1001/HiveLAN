<p align="center">
  <img src="docs/assets/hivelan-banner.svg" alt="HiveLAN" width="900" />
</p>

<h3 align="center">Let your Codex / Claude Code / Antigravity hand work to another computer.</h3>

<p align="center">
  The old MacBook, the iMac in the study, the Mac mini at the office — <b>put your idle machines to work for your AI agent.</b><br/>
  No networking knowledge, no SSH, no router port forwarding. <b>Tell your agent one sentence to install</b>, then as few as 4 steps per computer: 1 manual setup, 1 authorization, the rest automatic.
</p>

<p align="center">
  <a href="./README.md">简体中文</a>&nbsp;·&nbsp;<a href="./README_EN.md">English</a>
</p>

<p align="center">
  <img alt="status" src="https://img.shields.io/badge/status-early%20preview-f5a524?style=flat-square" />
  <img alt="platform" src="https://img.shields.io/badge/platform-macOS-5b5bd6?style=flat-square&logo=apple&logoColor=white" />
  <img alt="agents" src="https://img.shields.io/badge/works%20with-Claude%20Code%20%7C%20Codex%20%7C%20Antigravity-1d1f2b?style=flat-square" />
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-MIT-8b8bf0?style=flat-square" /></a>
</p>

---

## Get started

**You need:** two or more Macs (macOS only for now), Codex, Claude Code or Antigravity (experimental support via `agy`) on the computer you use every day, and one of them signed in on each helper (Codex can be authorized from your computer in step 3).

Give this sentence to Codex, Claude Code or Antigravity on the computer you use every day:

```text
Install HiveLAN for me: https://github.com/chenccc1001/HiveLAN
```

Your agent follows [`SKILL.md`](SKILL.md): it builds and installs HiveLAN, then opens a local web page. Sign in once with a **network account** (Google / Microsoft / Apple / GitHub — only used so your computers can find each other, unrelated to your AI accounts). This machine becomes your **main computer**: you watch the page and talk to your agent here; it hands work to helpers.

> Uncommitted local changes are **not** sent to other computers. Commit and push first, and the job runs on an exact `repo + commit`.

## Add a computer in 4 auto-checked steps

<p align="center"><img src="docs/assets/screen-adding.png" alt="Adding a computer" width="900" /></p>

1. **On the new computer** — paste the sentence the page gives you (it contains a one-time invite) to that computer's agent. It installs itself.
2. **Here** — click to open the sign-in page for the new computer (auto-discovered on the same Wi-Fi). Sign in with **the same network account you used on the main computer**.
3. **Here** — its AI is usually already signed in; if not, you can authorize Codex from this computer (Claude and Antigravity need one sign-in on that computer).
4. **Usually automatic** — a tiny test job runs; the step only turns green when the answer is correct.

Setup is fastest when both computers are on the same Wi-Fi and the helper is signed in to Codex or Claude. The page will guide you through any extra steps. If Antigravity is the only agent installed, click the test button on the web page once and explicitly ask for Antigravity on future jobs.

**Antigravity is experimental.** The full background workflow has yet to be tested. If you signed in to `agy` over SSH, the HiveLAN background service may miss that sign-in. Try running `agy` in Terminal on the helper itself, sign in, then click “重新检测” (check again) on the web page. If it still shows you as signed out, use Codex or Claude for now.

Then just talk to your agent: *"run this on a helper computer"*, *"run the full test suite on the iMac"*, *"ask the other computer's Claude to review this independently"*.

## How it fits together

- The **main computer** only sends work — it never accepts jobs.
- **Helpers** accept work only from the main computer. Removing (or pausing) a helper stops **new** jobs; an online helper is told right away, an offline one when it comes back. Jobs already running must be canceled separately.
- Advanced setting (off by default): let helpers send work to each other — only needed if your commanding agent lives on a helper. See [the lightweight setup](docs/08-进阶-极致轻量.md) (Chinese).
- Advanced settings also guide you to use **Orca** on the main computer (talk to your agent there; HiveLAN still dispatches) and to drive it from a phone. Those use **Orca's own authorization**, separate from HiveLAN: a connected phone can operate that computer's terminal, files and agents. Only connect your own devices; if a phone is lost, remove it from the paired devices in the main computer's Orca Mobile settings and confirm it is gone. Helpers do not need Orca.
- Pairing uses a one-time, 30-minute invite that pairs exactly one computer, with mutual HMAC verification; the secret itself is not sent between computers — but **it is inside the sentence you copy**, so only give it to the new computer's agent.
- Through HiveLAN's normal commands and APIs, a running remote job is blocked from dispatching, re-pairing or reconfiguring HiveLAN. This is HiveLAN's own restriction, not OS-level isolation: what files the agent can touch depends on that AI's own settings on that computer.
- Networking is an embedded, open-source Tailscale node (tsnet): end-to-end encrypted, direct when possible, encrypted relay otherwise. HiveLAN has no server of its own.
- Jobs run in fresh folders under `~/HiveLAN/jobs/`, registered project folders, or a git checkout of a given commit. Billing and usage limits follow the **AI account signed in on the computer doing the work**. Computers signed in to the same account share its limits.

Early preview (v0.6.4), macOS only. Most docs are in Chinese for now. MIT licensed.
