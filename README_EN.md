<p align="center">
  <img src="docs/assets/hive-story.svg?v=4" alt="One computer commands, several computers work: connect, fill the hive, dispatch, crown the queen" width="100%" />
</p>

<h1 align="center">HiveLAN</h1>

<h3 align="center">One computer commands. The others do the work.</h3>

<p align="center">
  Talk to the AI on your main Mac; it hands the heavy work to your other Macs.<br/>
  <a href="README.md">中文</a>
</p>

**For you if you** have several computers and several AI subscriptions, have an idle old Mac, or want to keep your main machine cool, quiet and its disk untouched.

- **Queen** = your main computer. It listens and assigns work.
- **Workers** = your other computers. They do the work.

## Start

**You need:** two Macs. On the main one, install and sign in to [Tailscale](https://tailscale.com/download), and install [Orca](https://github.com/stablyai/orca).

1. On the main Mac, open a Codex chat in Orca and send:
   ```text
   Install HiveLAN, connect one computer, then walk me through a practice run: https://github.com/chenccc1001/HiveLAN
   ```
2. On the other Mac, open Terminal, paste the line the AI gives you, and enter that Mac's login password.
3. Back on the main Mac, the AI finishes the rest and opens a `main-蜂王` (main queen) window in Orca for your first task.

> For AI assistants: read [hive/SKILL.md](hive/SKILL.md) first and follow it from install to the practice window. The user-facing text is Chinese for now.

Status: early beta, macOS only. HiveLAN only connects computers; each worker needs its own working network access to OpenAI. Only connect computers you own or fully trust: the queen has full control of every worker.

<sub>Not affiliated with Tailscale, Orca, OpenAI, Anthropic or Google. Icons in the animation belong to their owners. [MIT](LICENSE) licensed.</sub>
