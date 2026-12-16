<p align="center">
  <img src="docs/assets/hivelan-banner.svg" alt="HiveLAN" width="900" />
</p>

<h3 align="center">Let your Codex / Claude Code hand work to your other computers.</h3>

<p align="center">
  The old MacBook, the iMac in the study, the GPU box in the lab — <b>put your idle machines to work for your AI agent.</b><br/>
  No networking knowledge, no SSH, no open ports. <b>Tell your agent one sentence to install</b>, then four clicks per computer.
</p>

<p align="center">
  <a href="./README.md">简体中文</a>&nbsp;·&nbsp;<a href="./README_EN.md">English</a>
</p>

<p align="center">
  <img alt="status" src="https://img.shields.io/badge/status-early%20preview-f5a524?style=flat-square" />
  <img alt="platform" src="https://img.shields.io/badge/platform-macOS-5b5bd6?style=flat-square&logo=apple&logoColor=white" />
  <img alt="agents" src="https://img.shields.io/badge/works%20with-Claude%20Code%20%7C%20Codex-1d1f2b?style=flat-square" />
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-MIT-8b8bf0?style=flat-square" /></a>
</p>

---

## Get started

Give this sentence to Codex or Claude Code on your main computer:

```text
Install HiveLAN for me: https://github.com/chenccc1001/HiveLAN
```

Your agent follows [`SKILL.md`](SKILL.md): it builds and installs HiveLAN, then opens a local web page. Sign in once — this machine becomes your **main computer**.

## Add a computer in 4 auto-checked steps

<p align="center"><img src="docs/assets/screen-adding.png" alt="Adding a computer" width="900" /></p>

1. **On the new computer** — paste the sentence the page gives you (it contains a one-time invite) to that computer's agent. It installs itself.
2. **Here** — click to open the sign-in page for the new computer (auto-discovered on the same Wi-Fi).
3. **Here** — its AI is usually already signed in; if not, you can authorize Codex from this computer.
4. **Automatic** — a tiny test job runs; the step only turns green when the answer is correct.

Then just talk to your agent: *"run this on a helper computer"*, *"have the GPU box train this"*, *"ask the other computer's Claude to review this independently"*.

## How it fits together

- The **main computer** only sends work — it never accepts jobs.
- **Helpers** accept work from the main computer and from each other. Removing a helper on the main computer stops it immediately.
- Pairing uses a one-time, 30-minute invite with mutual HMAC verification; the secret never travels over the network.
- Networking is an embedded, open-source Tailscale node (tsnet): end-to-end encrypted, direct when possible, encrypted relay otherwise. HiveLAN has no server of its own.
- Jobs run in fresh folders under `~/HiveLAN/jobs/`, registered project folders, or a git checkout of a given commit, using **that computer's own** Codex / Claude subscription.

Early preview (v0.5), macOS only. Most docs are in Chinese for now. MIT licensed.
