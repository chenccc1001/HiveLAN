# 一起改 HiveLAN

[English below](#english)

**只是用的时候卡住了？** [填这张表](https://github.com/chenccc1001/HiveLAN/issues/new?template=stuck.yml)就行，不用懂代码。

想改代码或文档，直接提 PR。改动比较大的话，先开个 issue 说一声，免得白做。

## 收什么，不收什么

- **能让新手少卡住的，收。** 只会让程序变大、变复杂的，不收。HiveLAN 只管两件事：把几台电脑连起来，再教会主力电脑上的 Codex 派活。
- **只写实测过的。** 没测过的，写明「尚未实测」。
- **说人话。** 用的人可能从没打开过终端。先说结论，再说要点哪里。中文改了，英文跟着改。
- **不带私人信息。** 真的地址、设备名、账号名、邮箱、钥匙和邀请都不能写进来，截图也一样。用 `hive-a`、`100.x.y.z` 这样的代称。

## 东西放在哪

| 位置 | 做什么 |
|---|---|
| `hive/join.sh`、`hive/join.ps1` | 在另一台电脑上粘贴邀请以后跑的就是它，一个给 Mac，一个给 Windows |
| `hive/lib/` | 主力电脑上的 `hive` 命令 |
| `hive/SKILL.md`、`hive/MAIN.md` | 写给 AI 看的说明书：怎么接入，怎么派活 |
| `docs/01-接口约定.md` | 每条命令和文件的约定，改程序前先看 |
| `docs/02-内测记录.md` | 踩过的坑，每一条都写了怎么发现、怎么改的 |
| `docs/assets/src/` | 画插图的脚本，改图改这里 |

## 怎么测

在 Mac 上跑，几分钟。都在临时文件夹里做，不联网，不动你电脑上的设置：

```bash
bash hive/tests/run.sh
bash scripts/check-private.sh
```

脚本要能在 Mac 自带的 Bash 3.2 和 Windows 自带的 PowerShell 5.1 上跑。真的装一遍、连一遍、派一次活，由 `.github/workflows/` 里的 `real-*.yml` 在 GitHub 的临时电脑上做，不会碰你的电脑。

## English

**Just stuck while using it?** [Fill in this form](https://github.com/chenccc1001/HiveLAN/issues/new?template=stuck.yml). No coding needed.

Pull requests are welcome in English or Chinese. For anything big, please open an issue first.

- We take changes that keep a first-time user from getting stuck, and leave out those that only make the program bigger.
- Only claim what you have tested. Mark everything else as untested.
- User-facing text comes in Chinese and English. If you can only write one of them, say so in the PR.
- No private information: no real addresses, device names, account names, emails, keys or invitations, in text or in screenshots.
- On a Mac, run `bash hive/tests/run.sh` and `bash scripts/check-private.sh`. Both work in temporary folders, stay offline and leave your settings alone. Scripts must run on the Bash 3.2 and PowerShell 5.1 that ship with macOS and Windows.
